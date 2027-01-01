import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

/// Composite of several jobs' result images, one colour each, aligned by
/// their pixel size: a multi-channel overlay for jobs run per channel.
struct OverlayView: View {
    @Environment(EngineModel.self) private var model
    @State private var channels: [Channel] = []
    @State private var hideKeys = true
    @State private var composite: NSImage?
    @State private var rendering = false
    @State private var roi: CGRect?
    @State private var finestPixel: CGSize?

    struct Channel: Identifiable {
        let id = UUID()
        var job: String
        var colour: Tint = .red
        /// The colour when `colour` is `.custom`, from the colour panel's RGB or CMYK sliders.
        var custom: Color = .orange
        var opacity: Double = 1

        var ciColor: CIColor {
            if colour == .custom, let rgb = NSColor(custom).usingColorSpace(.sRGB) {
                return CIColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
            }
            return colour.ciColor
        }
    }

    enum Tint: String, CaseIterable, Identifiable {
        case red, green, blue, cyan, magenta, yellow, white, custom
        var id: String { rawValue }
        var title: String { self == .custom ? "Custom…" : rawValue.capitalized }
        var ciColor: CIColor {
            switch self {
            case .red: return CIColor(red: 1, green: 0, blue: 0)
            case .green: return CIColor(red: 0, green: 1, blue: 0)
            case .blue: return CIColor(red: 0.3, green: 0.3, blue: 1)
            case .cyan: return CIColor(red: 0, green: 1, blue: 1)
            case .magenta: return CIColor(red: 1, green: 0, blue: 1)
            case .yellow: return CIColor(red: 1, green: 1, blue: 0)
            case .white: return CIColor(red: 1, green: 1, blue: 1)
            case .custom: return CIColor(red: 1, green: 0.6, blue: 0)
            }
        }
        var swatch: Color {
            Color(red: Double(ciColor.red), green: Double(ciColor.green), blue: Double(ciColor.blue))
        }
    }

    /// A picture that can be a channel: a finished live job or a job opened from disk.
    struct Source: Identifiable {
        var id: String
        var title: String
        var image: NSImage?
        var nmPerPixel: CGSize?
    }

    private var sources: [Source] { OverlayView.sources(of: model) }

    /// Every finished job with a result image, live or opened from disk.
    static func sources(of model: EngineModel) -> [Source] {
        let live = model.jobs.filter { model.isFinished($0) && model.jobImages[$0.name]?.image != nil }.map {
            Source(id: "job:" + $0.name, title: model.title(of: $0), image: model.jobImages[$0.name]?.image, nmPerPixel: model.nmPerPixel(of: $0))
        }
        let archived = model.archived.map {
            Source(id: "archived:" + $0.stem, title: $0.title + " (from disk)",
                   image: $0.image.flatMap { NSImage(contentsOfFile: $0) }, nmPerPixel: model.nmPerPixel(ofArchived: $0))
        }
        return live + archived
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: Spacing.controls) {
                Text("Channels").font(.headline)
                if sources.isEmpty {
                    Text("Run a job per channel first, or open finished jobs from disk; jobs with a result image appear here.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach($channels) { $channel in
                    HStack(spacing: Spacing.controls) {
                        Picker("", selection: $channel.job) {
                            ForEach(sources) { source in Text(source.title).tag(source.id) }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                        Picker("", selection: $channel.colour) {
                            ForEach(Tint.allCases) { tint in
                                if tint == .custom {
                                    Label(tint.title, systemImage: "slider.horizontal.3").tag(tint)
                                } else {
                                    Label { Text(tint.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(tint.swatch) }.tag(tint)
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                        if channel.colour == .custom {
                            ColorPicker("", selection: $channel.custom, supportsOpacity: false)
                                .labelsHidden()
                                .help("Any colour: the colour panel has RGB and CMYK sliders")
                        }
                        Slider(value: $channel.opacity, in: 0...1).frame(width: 90)
                        Button { channels.removeAll { $0.id == channel.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain)
                    }
                }
                Button("Add Channel") { addChannel() }
                    .disabled(sources.isEmpty || channels.count >= 6)
                Toggle("Hide colour keys under the pictures", isOn: $hideKeys)
                    .help("Crops each image above its colour key, found as the first full-width coloured row from the bottom")
                Spacer()
                HStack(spacing: Spacing.controls) {
                    Button("Render") { render() }
                        .buttonStyle(.borderedProminent)
                        .disabled(channels.isEmpty)
                    Button("Export…") { export() }.disabled(composite == nil)
                }
                Text("Images are scaled to the finest pixel size among the channels and added together. The region and line tools work on the overlay as on a job's image.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.bar)
            .frame(minWidth: 420, maxWidth: 460)
            Group {
                if let composite {
                    ZoomableImageView(image: composite, roi: $roi, nmPerPixel: finestPixel, plotTitle: "overlay")
                        .padding(8)
                } else if rendering {
                    ProgressView("Rendering…")
                } else {
                    ContentUnavailableView("No overlay yet", systemImage: "square.3.layers.3d", description: Text("Add channels and press Render."))
                }
            }
            .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 960, minHeight: 620)
        .onAppear { if channels.isEmpty { addChannel(); addChannel() } }
    }

    private func addChannel() {
        let used = Set(channels.map(\.job))
        guard let source = sources.first(where: { !used.contains($0.id) }) ?? sources.first else { return }
        let tints: [Tint] = [.red, .green, .blue, .magenta, .cyan, .yellow]
        channels.append(Channel(job: source.id, colour: tints[channels.count % tints.count]))
    }

    private func render() {
        rendering = true
        composite = nil
        var layers: [(CGImage, CGSize, CIColor, Double)] = []
        for ch in channels {
            guard let source = sources.first(where: { $0.id == ch.job }), let image = source.image,
                  var cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let full = "\(cg.width)×\(cg.height)"
            if hideKeys, let cropped = OverlayCompositor.cropAboveKey(cg) { cg = cropped }
            let nm = source.nmPerPixel ?? CGSize(width: 10, height: 10)
            model.append(log: "overlay: \(source.title) \(full) px, \(nm.width)×\(nm.height) nm/px, kept \(cg.width)×\(cg.height)")
            layers.append((cg, nm, ch.ciColor, ch.opacity))
        }
        composite = OverlayCompositor.compose(layers)
        finestPixel = layers.map { $0.1.width }.min().map { CGSize(width: $0, height: $0) }
        if let composite { model.append(log: "overlay: composite \(Int(composite.size.width))×\(Int(composite.size.height))") }
        rendering = false
    }

    private func export() {
        guard let composite, let cg = composite.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "overlay.png"
        guard panel.runModal() == .OK, let url = panel.url,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
    }
}

enum OverlayCompositor {
    /// The engine draws a colour key under the picture: a full-width band of
    /// colour. Everything from that band down is dropped.
    static func cropAboveKey(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              ctx.data != nil else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let stride = ctx.bytesPerRow
        // The bitmap's rows run top-down. The key's gradient bar is the only
        // thing that lights nearly a whole row; the picture, the key's labels
        // and the scale bar never do. Scan the lower part for the first such
        // row and keep what lies above it.
        var top: Int? = nil
        for row in Int(Double(h) * 0.55)..<h {
            var lit = 0
            for x in 0..<w {
                let o = row * stride + x * 4
                if Int(bytes[o]) + Int(bytes[o + 1]) + Int(bytes[o + 2]) > 30 { lit += 1 }
            }
            if lit * 10 >= w * 6 { top = row; break }
        }
        guard let top else { return image }
        let keep = top - 12          // the writer leaves a 10 px border above the key
        guard keep > 16 else { return image }
        return image.cropping(to: CGRect(x: 0, y: 0, width: w, height: keep))
    }

    /// Tint each layer, scale it to the finest pixel size, and add them.
    static func compose(_ layers: [(image: CGImage, nmPerPixel: CGSize, tint: CIColor, opacity: Double)]) -> NSImage? {
        guard !layers.isEmpty else { return nil }
        let finest = layers.map { $0.nmPerPixel.width }.min()!
        var canvas = CGSize.zero
        for l in layers {
            let s = l.nmPerPixel.width / finest
            canvas.width = max(canvas.width, CGFloat(l.image.width) * s)
            canvas.height = max(canvas.height, CGFloat(l.image.height) * (l.nmPerPixel.height / finest))
        }
        var result: CIImage? = nil
        for l in layers {
            var ci = CIImage(cgImage: l.image)
            let mono = CIFilter.colorMonochrome()
            mono.inputImage = ci
            mono.color = CIColor(red: 1, green: 1, blue: 1)
            mono.intensity = 1
            ci = mono.outputImage ?? ci
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = ci
            let c = l.tint
            let a = CGFloat(l.opacity)
            matrix.rVector = CIVector(x: c.red * a, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: c.green * a, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: c.blue * a, w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            ci = matrix.outputImage ?? ci
            let sx = l.nmPerPixel.width / finest, sy = l.nmPerPixel.height / finest
            ci = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            // Align bottom-left (CoreImage origin) so the pictures' top-left corners coincide after the flip.
            let dy = canvas.height - ci.extent.height
            ci = ci.transformed(by: CGAffineTransform(translationX: 0, y: dy))
            if let r = result {
                let add = CIFilter.additionCompositing()
                add.inputImage = ci
                add.backgroundImage = r
                result = add.outputImage
            } else {
                result = ci
            }
        }
        guard let out = result else { return nil }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: canvas))
        let over = CIFilter.sourceOverCompositing()
        over.inputImage = out
        over.backgroundImage = black
        guard let final = over.outputImage?.cropped(to: CGRect(origin: .zero, size: canvas)),
              let cg = CIContext().createCGImage(final, from: final.extent) else { return nil }
        // A bitmap representation keeps the pixel size honest (NSImage(cgImage:) reports it scaled by the screen).
        let rep = NSBitmapImageRep(cgImage: cg)
        let picture = NSImage(size: NSSize(width: cg.width, height: cg.height))
        picture.addRepresentation(rep)
        return picture
    }
}
