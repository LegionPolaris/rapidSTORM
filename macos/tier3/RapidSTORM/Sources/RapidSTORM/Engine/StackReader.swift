import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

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

    /// A picture for the screen: a 16-bit grey file (the raw projection) is
    /// stretched between the darkest 0.01 % and the brightest 0.05 % of its
    /// pixels, so one hot pixel cannot darken the rest; any other file as is.
    static func displayImage(ofFile path: String) -> NSImage? {
        if let image = stretched(tiff: path) { return image }
        return NSImage(contentsOfFile: path)
    }

    /// The stretched picture written as an 8-bit PNG, for looking at.
    static func writeStretchedPNG(fromTIFF path: String, to url: URL) throws {
        guard let image = stretched(tiff: path), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure(message: "Could not read the projection.")
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure(message: "Could not write \(url.lastPathComponent).") }
    }

    private static func stretched(tiff path: String) -> NSImage? {
        guard let (values, w, h) = samples16(ofFile: path), !values.isEmpty else { return nil }
        var histogram = [Int](repeating: 0, count: 65536)
        for v in values { histogram[Int(v)] += 1 }
        func percentile(_ fraction: Double) -> Int {
            var seen = 0
            let target = max(1, Int(Double(values.count) * fraction))
            for (v, n) in histogram.enumerated() { seen += n; if seen >= target { return v } }
            return 65535
        }
        let low = percentile(0.0001), high = max(percentile(0.9995), low + 1)
        let scale = 255.0 / Double(high - low)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 1, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceWhite,
                                         bytesPerRow: w, bitsPerPixel: 8), let bytes = rep.bitmapData else { return nil }
        for i in 0..<(w * h) {
            let v = (Double(Int(values[i]) - low) * scale).rounded()
            bytes[i] = UInt8(min(max(v, 0), 255))
        }
        let image = NSImage(size: NSSize(width: w, height: h))
        image.addRepresentation(rep)
        return image
    }

    /// The 16-bit samples of a single-channel 16-bit image file, row-major; nil for any other file.
    private static func samples16(ofFile path: String) -> (values: [UInt16], width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cg.bitsPerComponent == 16, cg.bitsPerPixel == 16,
              let data = cg.dataProvider?.data as Data? else { return nil }
        let w = cg.width, h = cg.height, stride = cg.bytesPerRow
        guard data.count >= stride * h else { return nil }
        let little = cg.byteOrderInfo == .order16Little
        var out = [UInt16](repeating: 0, count: w * h)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let o = y * stride + x * 2
                    out[y * w + x] = little ? UInt16(p[o]) | UInt16(p[o + 1]) << 8 : UInt16(p[o]) << 8 | UInt16(p[o + 1])
                }
            }
        }
        return (out, w, h)
    }

    /// The maximum of every pixel over all frames, written as a 16-bit TIFF of the raw counts.
    static func projection(of path: String, to output: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await run(["mip", path, output]) { line in
            let parts = line.split(separator: " ")
            if parts.count == 3, parts[0] == "progress", let i = Double(parts[1]), let n = Double(parts[2]), n > 0 { progress(i / n) }
        }
    }
}
