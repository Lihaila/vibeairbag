// Assembles window captures into a looping GIF.
//   swift tools/frames-to-gif.swift <frames-dir> <out.gif> [width]
// frames-dir holds NNNN.png plus times.txt (one capture time in seconds per frame). Frames
// identical to the previous one are merged so the delay stays true to real time.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let dir = URL(fileURLWithPath: args[1])
let out = URL(fileURLWithPath: args[2])
let width = args.count > 3 ? Int(args[3])! : 1080
let times = try! String(contentsOf: dir.appendingPathComponent("times.txt"), encoding: .utf8)
    .split(separator: "\n").compactMap { Double($0) }
let files = (try! FileManager.default.contentsOfDirectory(atPath: dir.path)).filter { $0.hasSuffix(".png") }.sorted()

func load(_ name: String) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(name) as CFURL, nil),
          let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let h = Int(Double(full.height) * Double(width) / Double(full.width))
    let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(full, in: CGRect(x: 0, y: 0, width: width, height: h))
    return ctx.makeImage()
}

func bytes(_ img: CGImage) -> Data {
    NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) ?? Data()
}

var frames: [(CGImage, Double)] = []
var last = Data()
for (i, name) in files.enumerated() {
    guard let img = load(name) else { continue }
    let delay = i + 1 < times.count ? max(0.05, times[i + 1] - times[i]) : 2.0
    let b = bytes(img)
    if b == last, !frames.isEmpty {
        frames[frames.count - 1].1 += delay
    } else {
        frames.append((img, delay))
        last = b
    }
}
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (img, delay) in frames {
    CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                                         kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
}
CGImageDestinationFinalize(dest)
print("wrote \(out.path): \(frames.count) frames from \(files.count) captures")
