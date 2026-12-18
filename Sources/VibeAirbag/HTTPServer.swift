import Foundation
import Network
import os

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]   // lower-cased names
}

struct HTTPResponse: Sendable {
    var status: Int
    var body: Data
    var contentType = "application/json; charset=utf-8"

    static func json(_ status: Int, _ object: [String: Any]) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, body: data + Data("\n".utf8))
    }
}

/// Lets a long-polling handler learn that the client hung up while it was still waiting.
final class ConnectionContext: Sendable {
    private let state = OSAllocatedUnfairLock<(gone: Bool, handler: (@Sendable () -> Void)?)>(initialState: (false, nil))

    func onClientGone(_ handler: @escaping @Sendable () -> Void) {
        let fireNow = state.withLock { s -> Bool in
            if s.gone { return true }
            s.handler = handler
            return false
        }
        if fireNow { handler() }
    }

    /// Called once the response is ready, so a normal close is not reported as an abandon.
    func finish() { state.withLock { $0.handler = nil } }

    fileprivate func markGone() {
        let handler = state.withLock { s -> (@Sendable () -> Void)? in
            s.gone = true
            defer { s.handler = nil }
            return s.handler
        }
        handler?()
    }
}

enum ServerState: Sendable, Equatable {
    case starting
    case listening(port: UInt16)
    case failed(String)
}

/// A deliberately tiny HTTP/1.1 server (GET only, Connection: close) bound to 127.0.0.1.
final class HTTPServer: Sendable {
    typealias Handler = @Sendable (HTTPRequest, ConnectionContext) async -> HTTPResponse

    private let ports: [UInt16]
    private let handler: Handler
    private let onState: @Sendable (ServerState) -> Void
    private let queue = DispatchQueue(label: "vibeairbag.http", attributes: .concurrent)
    private let listener = OSAllocatedUnfairLock<NWListener?>(initialState: nil)

    /// Tries `ports` in order and stays on the first one that binds.
    init(ports: [UInt16], onState: @escaping @Sendable (ServerState) -> Void, handler: @escaping Handler) {
        self.ports = ports
        self.onState = onState
        self.handler = handler
    }

    func start() { start(index: 0, lastError: nil) }

    private func start(index: Int, lastError: String?) {
        guard index < ports.count else {
            onState(.failed(lastError ?? "No port available"))
            return
        }
        let port = ports[index]
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            onState(.failed("Invalid port \(port)"))
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)

        let l: NWListener
        do {
            l = try NWListener(using: params)
        } catch {
            start(index: index + 1, lastError: "Cannot listen on 127.0.0.1:\(port): \(error.localizedDescription)")
            return
        }
        let onState = self.onState
        l.stateUpdateHandler = { [weak self, weak l] state in
            switch state {
            case .ready:
                onState(.listening(port: port))
            case .failed(let error), .waiting(let error):
                l?.cancel()
                let msg: String
                if case .posix(let code) = error, code == .EADDRINUSE {
                    msg = "Ports \(self?.ports.first ?? port)–\(port) are all in use"
                } else {
                    msg = error.localizedDescription
                }
                Log.info("PORT \(port) unavailable (\(error.localizedDescription))")
                self?.start(index: index + 1, lastError: msg)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.withLock { $0 = l }
        l.start(queue: queue)
    }

    func stop() {
        listener.withLock { $0?.cancel(); $0 = nil }
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHead(conn, buffer: Data())
    }

    private func receiveHead(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.dispatch(conn, head: head)
            } else if isComplete || error != nil || buffer.count > 32_768 {
                conn.cancel()
            } else {
                self.receiveHead(conn, buffer: buffer)
            }
        }
    }

    private func dispatch(_ conn: NWConnection, head: String) {
        guard let request = Self.parse(head) else {
            send(conn, HTTPResponse.json(400, ["status": "BAD_REQUEST"]))
            return
        }
        let context = ConnectionContext()
        // Any further read finishing means the client closed its end: it stopped waiting.
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            if isComplete || error != nil { context.markGone() }
        }
        let handler = self.handler
        Task {
            let response = await handler(request, context)
            context.finish()
            self.send(conn, response)
        }
    }

    private func send(_ conn: NWConnection, _ response: HTTPResponse) {
        let reason = Self.reasons[response.status] ?? "Status"
        var head = "HTTP/1.1 \(response.status) \(reason)\r\n"
        head += "Content-Type: \(response.contentType)\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static let reasons: [Int: String] = [
        200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
        408: "Request Timeout", 409: "Conflict", 423: "Locked", 499: "Client Closed Request",
    ]

    static func parse(_ head: String) -> HTTPRequest? {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ", omittingEmptySubsequences: true) ?? []
        guard parts.count >= 2 else { return nil }
        let target = String(parts[1])
        guard let comps = URLComponents(string: "http://localhost" + (target.hasPrefix("/") ? target : "/" + target)) else { return nil }
        var query: [String: String] = [:]
        for item in comps.queryItems ?? [] { query[item.name] = item.value ?? "" }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return HTTPRequest(method: String(parts[0]).uppercased(), path: comps.path, query: query, headers: headers)
    }
}
