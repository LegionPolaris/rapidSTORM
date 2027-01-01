import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Pixel-wise similarity of two jobs' renders, after the Colocalization
/// Colormap of Jaskolski et al. (2005): each pixel's normalized mean
/// deviation product nMDP = (A − Ā)(B − B̄) / ((Amax − Ā)(Bmax − B̄)) runs from
/// −1 (one bright where the other is dark) through 0 to +1 (bright or dark
/// together), shown on a jet colour map; the index of correlation Icorr is
/// the share of pixels with a positive nMDP. Pearson's r is given as well.
struct ColocalizationView: View {
    @Environment(EngineModel.self) private var model
    @State private var first = ""
    @State private var second = ""
    @State private var hideKeys = true
    @State private var ignoreDark = false
    @State private var result: Colocalization.Result?
    @State private var roi: CGRect?
    @State private var computing = false

    private var sources: [OverlayView.Source] { OverlayView.sources(of: model) }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: Spacing.controls) {
                Text("Jobs").font(.headline)
                if sources.count < 2 {
                    Text("Two finished jobs with a result image are needed; run them, or open finished jobs from disk.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Picker("First", selection: $first) { ForEach(sources) { Text($0.title).tag($0.id) } }
                Picker("Second", selection: $second) { ForEach(sources) { Text($0.title).tag($0.id) } }
                Toggle("Hide colour keys under the pictures", isOn: $hideKeys)
                    .help("Crops each image above its colour key before comparing")
                Toggle("Leave out pixels dark in both", isOn: $ignoreDark)
                    .help("Background that is empty in both renders counts as agreement in the original method; leave it out to compare the structures only")
                HStack(spacing: Spacing.controls) {
                    Button("Compare") { compare() }
                        .buttonStyle(.borderedProminent)
                        .disabled(first.isEmpty || second.isEmpty || first == second || computing)
                    Button("Export…") { export() }.disabled(result == nil)
                }
                if let result {
                    Divider()
                    HStack(alignment: .top, spacing: 24) {
                        Stat(title: "Icorr", value: String(format: "%.3f", result.icorr))
                        Stat(title: "Pearson r", value: String(format: "%.3f", result.pearson))
                        Stat(title: "Pixels", value: "\(result.pixels)")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LinearGradient(colors: stride(from: -1.0, through: 1.0, by: 0.125).map { Colocalization.jetColor($0) },
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(height: 12)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                        HStack {
                            Text("−1 opposite").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("0").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("+1 together").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("nMDP per pixel. Icorr is the share of pixels with a positive nMDP (0.5 would be chance); r is Pearson's correlation of the two renders' brightness.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("After Jaskolski, Mulnaes, Hoffmann & Haas (2005): Colocalization Colormap. Both renders are scaled to the finer pixel size first.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.bar)
            .frame(minWidth: 360, maxWidth: 400)
            Group {
                if let result {
                    ZoomableImageView(image: result.image, roi: $roi, nmPerPixel: result.nmPerPixel, plotTitle: "colocalisation")
                        .padding(8)
                } else if computing {
                    ProgressView("Comparing…")
                } else {
                    ContentUnavailableView("No comparison yet", systemImage: "circle.lefthalf.filled", description: Text("Pick two jobs and press Compare."))
                }
            }
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 960, minHeight: 620)
        .onAppear {
            if first.isEmpty, let a = sources.first { first = a.id }
            if second.isEmpty, let b = sources.dropFirst().first { second = b.id }
        }
    }

    private func compare() {
        guard let a = sources.first(where: { $0.id == first }), let b = sources.first(where: { $0.id == second }),
              var ia = a.image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              var ib = b.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        if hideKeys {
            if let c = OverlayCompositor.cropAboveKey(ia) { ia = c }
            if let c = OverlayCompositor.cropAboveKey(ib) { ib = c }
        }
        let nmA = a.nmPerPixel ?? CGSize(width: 10, height: 10), nmB = b.nmPerPixel ?? CGSize(width: 10, height: 10)
        computing = true
        result = nil
        roi = nil
        let ignore = ignoreDark
        Task.detached(priority: .userInitiated) {
            let r = Colocalization.compute((ia, nmA), (ib, nmB), ignoreDark: ignore)
            await MainActor.run {
                result = r
                computing = false
                if let r { model.append(log: String(format: "colocalisation: %@ vs %@: Icorr %.3f, r %.3f over %d px", a.title, b.title, r.icorr, r.pearson, r.pixels)) }
            }
        }
    }

    private func export() {
        guard let result, let cg = result.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "colocalisation.png"
        guard panel.runModal() == .OK, let url = panel.url,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
    }
}

enum Colocalization {
    struct Result: Sendable {
        let image: NSImage
        let icorr: Double
        let pearson: Double
        let pixels: Int
        let nmPerPixel: CGSize
    }

    /// Both renders as grey values on one canvas at the finer pixel size,
    /// then nMDP per pixel on a jet map.
    nonisolated static func compute(_ a: (image: CGImage, nm: CGSize), _ b: (image: CGImage, nm: CGSize), ignoreDark: Bool) -> Result? {
        let finest = min(a.nm.width, b.nm.width)
        guard finest > 0 else { return nil }
        func scaled(_ img: CGImage, _ nm: CGSize) -> (Int, Int) {
            (Int((Double(img.width) * nm.width / finest).rounded()), Int((Double(img.height) * nm.height / finest).rounded()))
        }
        let (wa, ha) = scaled(a.image, a.nm), (wb, hb) = scaled(b.image, b.nm)
        let w = max(wa, wb), h = max(ha, hb)
        guard w > 0, h > 0, w * h < 64_000_000, let ga = grey(a.image, w, h, wa, ha), let gb = grey(b.image, w, h, wb, hb) else { return nil }
        let n = w * h
        var mask = [Bool](repeating: true, count: n)
        if ignoreDark { for i in 0..<n { mask[i] = ga[i] > 0 || gb[i] > 0 } }
        var count = 0, sumA = 0.0, sumB = 0.0
        for i in 0..<n where mask[i] { count += 1; sumA += Double(ga[i]); sumB += Double(gb[i]) }
        guard count > 1 else { return nil }
        let meanA = sumA / Double(count), meanB = sumB / Double(count)
        var maxA = 0.0, maxB = 0.0, sAB = 0.0, sAA = 0.0, sBB = 0.0
        for i in 0..<n where mask[i] {
            let da = Double(ga[i]) - meanA, db = Double(gb[i]) - meanB
            maxA = max(maxA, Double(ga[i])); maxB = max(maxB, Double(gb[i]))
            sAB += da * db; sAA += da * da; sBB += db * db
        }
        let denominator = (maxA - meanA) * (maxB - meanB)
        guard denominator > 0 else { return nil }
        let pearson = sAA > 0 && sBB > 0 ? sAB / (sAA * sBB).squareRoot() : 0
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 3,
                                         hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 3, bitsPerPixel: 24),
              let bytes = rep.bitmapData else { return nil }
        var positive = 0
        for i in 0..<n {
            let o = i * 3
            guard mask[i] else { bytes[o] = 0; bytes[o + 1] = 0; bytes[o + 2] = 0; continue }
            let value = (Double(ga[i]) - meanA) * (Double(gb[i]) - meanB) / denominator
            if value > 0 { positive += 1 }
            let (r, g, bl) = jet(min(max(value, -1), 1))
            bytes[o] = r; bytes[o + 1] = g; bytes[o + 2] = bl
        }
        let image = NSImage(size: NSSize(width: w, height: h))
        image.addRepresentation(rep)
        return Result(image: image, icorr: Double(positive) / Double(count), pearson: pearson, pixels: count,
                      nmPerPixel: CGSize(width: finest, height: finest))
    }

    /// A render drawn as 8-bit grey into the top-left of a w × h canvas, at dw × dh pixels, without smoothing.
    private nonisolated static func grey(_ image: CGImage, _ w: Int, _ h: Int, _ dw: Int, _ dh: Int) -> [UInt8]? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: h - dh, width: dw, height: dh))
        let stride = ctx.bytesPerRow
        let p = data.bindMemory(to: UInt8.self, capacity: stride * h)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { out[y * w + x] = p[y * stride + x] } }
        return out
    }

    /// The jet colour map over −1…+1: blue through cyan, green and yellow to red.
    nonisolated static func jet(_ value: Double) -> (UInt8, UInt8, UInt8) {
        let x = (value + 1) / 2
        func channel(_ centre: Double) -> UInt8 { UInt8((min(max(1.5 - abs(4 * x - centre), 0), 1) * 255).rounded()) }
        return (channel(3), channel(2), channel(1))
    }

    static func jetColor(_ value: Double) -> Color {
        let (r, g, b) = jet(value)
        return Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}
