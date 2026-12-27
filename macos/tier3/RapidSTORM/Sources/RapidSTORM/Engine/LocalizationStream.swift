import Foundation
import Observation

/// Follows a job's localizations file while the engine writes it and keeps
/// a count of localizations per frame, so the job page can plot the run as
/// it happens. The engine appends to the file in blocks, so the plot trails
/// the computation by a block, not by the whole job.
@MainActor @Observable final class LocalizationStream {
    /// Paths the file may have; the first that exists is followed. Asked
    /// anew at each poll, as the job's tree is still arriving when the
    /// stream is made.
    let candidates: @MainActor () -> [String]
    private(set) var path: String?
    /// Index = frame number, value = localizations found in that frame.
    private(set) var countsPerFrame: [Int32] = []
    private(set) var total = 0
    private(set) var lastFrame = -1

    private var bytesRead: UInt64 = 0
    private var frameColumn: Int?
    private var carry = Data()
    private var busy = false

    init(candidates: @escaping @MainActor () -> [String]) { self.candidates = candidates }

    struct Bin: Identifiable {
        let start: Int, end: Int, count: Int
        var id: Int { start }
        var width: Int { end - start }
        var perFrame: Double { Double(count) / Double(max(1, width)) }
    }

    /// The per-frame counts folded into at most `maxBins` equal-width bins.
    func bins(maxBins: Int = 300) -> [Bin] {
        let n = countsPerFrame.count
        guard n > 0 else { return [] }
        let width = max(1, Int((Double(n) / Double(maxBins)).rounded(.up)))
        var out: [Bin] = []
        var start = 0
        while start < n {
            let end = min(n, start + width)
            var sum = 0
            for f in start..<end { sum += Int(countsPerFrame[f]) }
            out.append(Bin(start: start, end: end, count: sum))
            start = end
        }
        return out
    }

    /// Read whatever the engine appended since the last poll.
    func poll() {
        guard !busy else { return }
        if path == nil {
            path = candidates().first { FileManager.default.fileExists(atPath: $0) }
            guard path != nil else { return }
        }
        guard let p = path else { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? UInt64 ?? 0
        if size < bytesRead {
            // The file was rewritten (a new job with the same name): start over.
            countsPerFrame = []; total = 0; lastFrame = -1; bytesRead = 0; frameColumn = nil; carry = Data()
        }
        guard size > bytesRead else { return }
        busy = true
        let offset = bytesRead, column = frameColumn, pending = carry
        Task.detached(priority: .utility) {
            let chunk = LocalizationStream.read(path: p, offset: offset, carry: pending, column: column)
            await MainActor.run { self.apply(chunk) }
        }
    }

    private func apply(_ chunk: Chunk) {
        busy = false
        bytesRead += UInt64(chunk.consumed)
        carry = chunk.carry
        frameColumn = chunk.column
        guard !chunk.frames.isEmpty else { return }
        let top = Int(chunk.frames.max()!)
        if countsPerFrame.count <= top {
            countsPerFrame.append(contentsOf: repeatElement(0, count: top + 1 - countsPerFrame.count))
        }
        for f in chunk.frames { countsPerFrame[Int(f)] += 1 }
        total += chunk.frames.count
        lastFrame = max(lastFrame, top)
    }

    struct Chunk: Sendable {
        var consumed = 0
        var carry = Data()
        var column: Int?
        var frames: [Int32] = []
    }

    /// Parse the bytes appended after `offset`: the `#` header line gives the
    /// column of the frame number, every other line is one localization.
    nonisolated static func read(path: String, offset: UInt64, carry: Data, column: Int?) -> Chunk {
        var chunk = Chunk(column: column)
        guard let handle = FileHandle(forReadingAtPath: path) else { return chunk }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let fresh = try? handle.read(upToCount: 32 << 20), !fresh.isEmpty else { return chunk }
        chunk.consumed = fresh.count
        var data = carry
        data.append(fresh)
        let lastNewline = data.lastIndex(of: 0x0A)
        guard let lastNewline else { chunk.carry = data; return chunk }
        chunk.carry = data[(lastNewline + 1)...]
        let body = data[..<lastNewline]
        chunk.frames.reserveCapacity(body.count / 40)
        body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var lineStart = 0
            let n = bytes.count
            while lineStart <= n {
                var lineEnd = lineStart
                while lineEnd < n, bytes[lineEnd] != 0x0A { lineEnd += 1 }
                if lineEnd > lineStart {
                    if bytes[lineStart] == UInt8(ascii: "#") {
                        if chunk.column == nil {
                            let header = String(decoding: UnsafeBufferPointer(rebasing: bytes[lineStart..<lineEnd]), as: UTF8.self)
                            chunk.column = frameColumn(inHeader: header)
                        }
                    } else if let col = chunk.column, let frame = token(col, in: bytes, from: lineStart, to: lineEnd) {
                        chunk.frames.append(frame)
                    }
                }
                lineStart = lineEnd + 1
            }
        }
        return chunk
    }

    /// Position of the `ImageNumber` field among the `identifier="…"` attributes.
    nonisolated private static func frameColumn(inHeader header: String) -> Int? {
        var index = 0
        var rest = Substring(header)
        while let r = rest.range(of: "identifier=\"") {
            let after = rest[r.upperBound...]
            if after.hasPrefix("ImageNumber") { return index }
            index += 1
            rest = after
        }
        return nil
    }

    /// The `index`-th whitespace-separated integer on the line.
    nonisolated private static func token(_ index: Int, in bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> Int32? {
        var i = start, field = 0
        while i < end {
            while i < end, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 }
            guard i < end else { return nil }
            if field == index {
                var value: Int32 = 0
                var any = false
                while i < end, bytes[i] >= 0x30, bytes[i] <= 0x39 {
                    value = value &* 10 &+ Int32(bytes[i] - 0x30); i += 1; any = true
                }
                return any ? value : nil
            }
            while i < end, bytes[i] != 0x20, bytes[i] != 0x09 { i += 1 }
            field += 1
        }
        return nil
    }
}
