import Darwin
import Foundation
import Observation

struct SnapshotRecord: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let date: Date
    let agent: String
    let originalPath: String
    let snapshotPath: String
    /// true when the copy is an APFS clone (shares blocks with the original, ~0 bytes on disk).
    let isClone: Bool

    var fileName: String { (originalPath as NSString).lastPathComponent }
}

enum FileCloner {
    /// APFS copy-on-write clone (the syscall behind `cp -c`). Falls back to a byte copy when the
    /// destination is on a different volume or the filesystem is not APFS. Returns true for a clone.
    static func cloneOrCopy(from src: String, to dst: String) throws -> Bool {
        if clonefile(src, dst, 0) == 0 { return true }
        let err = errno
        if err == EEXIST { throw POSIXError(.EEXIST) }
        try FileManager.default.copyItem(atPath: src, toPath: dst)
        return false
    }

    static func isRegularFile(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }
}

/// APFS snapshots taken right before each write lock is granted, plus one-click rewind.
@MainActor
@Observable
final class SnapshotStore {
    let directory: URL
    private(set) var records: [SnapshotRecord] = []   // newest first
    private(set) var lastError: String?

    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    var recent: [SnapshotRecord] { Array(records.prefix(10)) }

    /// Snapshots `path` if it is an existing regular file. New files have nothing to protect.
    @discardableResult
    func capture(path: String, agent: String) async -> SnapshotRecord? {
        let dir = directory.path
        let id = UUID()
        let result: Result<SnapshotRecord, Error>? = await Task.detached(priority: .userInitiated) {
            guard FileCloner.isRegularFile(path) else { return nil }
            let stamp = Self.fileStamp(Date())
            let name = "\(stamp)-\(id.uuidString.prefix(8))-\((path as NSString).lastPathComponent)"
            let dst = (dir as NSString).appendingPathComponent(name)
            do {
                let cloned = try FileCloner.cloneOrCopy(from: path, to: dst)
                return .success(SnapshotRecord(id: id, date: Date(), agent: agent, originalPath: path,
                                               snapshotPath: dst, isClone: cloned))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .none:
            return nil
        case .failure(let error):
            lastError = "Snapshot failed for \((path as NSString).lastPathComponent): \(error.localizedDescription)"
            Log.info("SNAPSHOT-ERROR \(path): \(error)")
            return nil
        case .success(let record):
            records.insert(record, at: 0)
            Log.info("SNAPSHOT \(record.isClone ? "apfs-clone" : "copy") \(path) -> \(record.snapshotPath)")
            prune()
            save()
            return record
        }
    }

    /// Restores a snapshot over its original path. The current version is snapshotted first, so a
    /// rewind can itself be rewound. The swap is an atomic rename inside the target's directory.
    func rewind(_ record: SnapshotRecord) async throws {
        guard FileManager.default.fileExists(atPath: record.snapshotPath) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: record.snapshotPath])
        }
        await capture(path: record.originalPath, agent: "before-rewind")
        let original = record.originalPath
        let snapshot = record.snapshotPath
        try await Task.detached(priority: .userInitiated) {
            let parent = (original as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
            let tmp = (parent as NSString).appendingPathComponent(".vibeairbag-rewind-\(UUID().uuidString)")
            _ = try FileCloner.cloneOrCopy(from: snapshot, to: tmp)
            if rename(tmp, original) != 0 {
                let code = errno
                try? FileManager.default.removeItem(atPath: tmp)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }.value
        lastError = nil
        Log.info("REWIND \(original) <- \(snapshot)")
    }

    func clearError() { lastError = nil }

    // MARK: Persistence

    private func prune() {
        guard records.count > Airbag.snapshotsKept else { return }
        let dropped = records[Airbag.snapshotsKept...]
        for record in dropped { try? FileManager.default.removeItem(atPath: record.snapshotPath) }
        records.removeLast(records.count - Airbag.snapshotsKept)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(records) { try? data.write(to: indexURL, options: .atomic) }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? decoder.decode([SnapshotRecord].self, from: data) else { return }
        records = saved.filter { FileManager.default.fileExists(atPath: $0.snapshotPath) }
    }

    nonisolated private static func fileStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: date)
    }
}
