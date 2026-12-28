import AppKit
import Foundation

/// Frames of an image stack, read through the bundled `rapidstorm-stack`
/// helper (libtiff, as the engine uses: ImageIO cannot decode the OME-TIFF
/// stacks cameras write). Used for the frame preview before a run and for a
/// projection built after one.
enum StackReader {
    struct Info: Equatable {
        var frames: Int
        var width: Int
        var height: Int
        var bits: Int
    }

    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static var tool: URL? {
        let url = EngineLocation.locate()?.stackTool
        return url.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }

    private static func run(_ arguments: [String], lines: (@Sendable (String) -> Void)? = nil) async throws -> Data {
        guard let tool else { throw Failure(message: "The stack reader is missing from the app bundle.") }
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let data: Data
        if let lines {
            var collected = Data()
            for try await line in out.fileHandleForReading.bytes.lines {
                lines(line)
                collected.append(contentsOf: (line + "\n").utf8)
            }
            data = collected
        } else {
            data = try await Task.detached { out.fileHandleForReading.readDataToEndOfFile() }.value
        }
        let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        await Task.detached { process.waitUntilExit() }.value
        guard process.terminationStatus == 0 else {
            throw Failure(message: errText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Could not read the stack." : errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return data
    }

    /// Frame count and size; walks the whole file once (a few seconds for a 2 GB stack).
    static func info(of path: String) async throws -> Info {
        let text = String(data: try await run(["info", path]), encoding: .utf8) ?? ""
        var values: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2, let v = Int(parts[1]) { values[String(parts[0])] = v }
        }
        guard let frames = values["frames"], let width = values["width"], let height = values["height"] else {
            throw Failure(message: "Could not read the stack's size.")
        }
        return Info(frames: frames, width: width, height: height, bits: values["bits"] ?? 16)
    }

    /// One frame as an 8-bit grey picture, stretched between the darkest and
    /// brightest half-permille of its pixels so a dim camera frame is visible.
    static func frame(_ index: Int, of path: String, info: Info) async throws -> NSImage {
        let data = try await run(["frame", path, String(index)])
        let count = info.width * info.height
        guard data.count >= count * 2 else { throw Failure(message: "Frame \(index) is incomplete.") }
        let pixels = data.withUnsafeBytes { raw in Array(raw.bindMemory(to: UInt16.self).prefix(count)) }
        var histogram = [Int](repeating: 0, count: 65536)
        for v in pixels { histogram[Int(v)] += 1 }
        func percentile(_ fraction: Double) -> Int {
            var seen = 0
            let target = Int(Double(count) * fraction)
            for (v, n) in histogram.enumerated() { seen += n; if seen >= target { return v } }
            return 65535
        }
        let low = percentile(0.0005), high = max(percentile(0.9995), low + 1)
        let scale = 255.0 / Double(high - low)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: info.width, pixelsHigh: info.height, bitsPerSample: 8,
                                         samplesPerPixel: 1, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceWhite,
                                         bytesPerRow: info.width, bitsPerPixel: 8), let bytes = rep.bitmapData else {
            throw Failure(message: "Could not build the frame picture.")
        }
        for i in 0..<count {
            let v = (Double(Int(pixels[i]) - low) * scale).rounded()
            bytes[i] = UInt8(min(max(v, 0), 255))
        }
        let image = NSImage(size: NSSize(width: info.width, height: info.height))
        image.addRepresentation(rep)
        return image
    }

    /// The maximum of every pixel over all frames, written as a 16-bit TIFF.
    static func projection(of path: String, to output: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await run(["mip", path, output]) { line in
            let parts = line.split(separator: " ")
            if parts.count == 3, parts[0] == "progress", let i = Double(parts[1]), let n = Double(parts[2]), n > 0 { progress(i / n) }
        }
    }
}
