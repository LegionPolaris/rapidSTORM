import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// The pixels of a result image as 16-bit RGB, read once per image.
/// Result PNGs are 16-bit, so the profile keeps the full range (0–65535)
/// instead of the 8-bit values the screen shows.
final class PixelBuffer {
    let width: Int, height: Int
    let samples: [UInt16]   // RGBA, 4 per pixel, rows top-down
    let depth16: Bool

    private init(width: Int, height: Int, samples: [UInt16], depth16: Bool) {
        self.width = width; self.height = height; self.samples = samples; self.depth16 = depth16
    }

    private static var cache: (image: ObjectIdentifier, size: NSSize, buffer: PixelBuffer)?

    static func of(_ image: NSImage) -> PixelBuffer? {
        if let c = cache, c.image == ObjectIdentifier(image), c.size == image.size { return c.buffer }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        var samples = [UInt16](repeating: 0, count: w * h * 4)
        var depth16 = true
        let drawn = samples.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !drawn {
            // No 16-bit context here: fall back to 8 bits, scaled to the same range.
            depth16 = false
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            for i in 0..<bytes.count { samples[i] = UInt16(bytes[i]) * 257 }
        }
        // A bitmap context stores its rows top-down, as the image does.
        let buffer = PixelBuffer(width: w, height: h, samples: samples, depth16: depth16)
        cache = (ObjectIdentifier(image), image.size, buffer)
        return buffer
    }

    /// Value at an image pixel (origin top left) for one channel choice.
    func value(x: Int, y: Int, channel: ProfileChannel) -> Double? {
        guard x >= 0, x < width, y >= 0, y < height else { return nil }
        let o = (y * width + x) * 4
        let r = Double(samples[o]), g = Double(samples[o + 1]), b = Double(samples[o + 2])
        switch channel {
        case .mean: return (r + g + b) / 3
        case .red: return r
        case .green: return g
        case .blue: return b
        case .max: return Swift.max(r, g, b)
        }
    }
}

enum ProfileChannel: String, CaseIterable, Identifiable {
    case mean = "Mean", red = "Red", green = "Green", blue = "Blue", max = "Brightest"
    var id: String { rawValue }
}

/// Brightness along a line drawn on the result image, one sample per image
/// pixel of length, averaged across the line's width as in Fiji's Plot Profile.
struct LineProfile {
    struct Sample: Identifiable {
        let id: Int
        let distance: Double   // along the line, in image pixels
        let value: Double      // gray value, 0–65535
    }

    let samples: [Sample]
    let width: Int
    let channel: ProfileChannel

    static func sample(_ image: NSImage, from a: CGPoint, to b: CGPoint, width: Int = 1, channel: ProfileChannel = .mean) -> LineProfile? {
        guard let pixels = PixelBuffer.of(image) else { return nil }
        let length = hypot(b.x - a.x, b.y - a.y)
        let count = max(Int(length.rounded()), 1)
        let dx = length > 0 ? (b.x - a.x) / length : 1, dy = length > 0 ? (b.y - a.y) / length : 0
        let nx = -dy, ny = dx   // unit normal, for the width
        let w = max(width, 1)
        var samples: [Sample] = []
        samples.reserveCapacity(count + 1)
        for i in 0...count {
            let t = Double(i) / Double(count)
            let cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t
            var sum = 0.0, n = 0
            for k in 0..<w {
                let offset = Double(k) - Double(w - 1) / 2
                let x = Int((cx + nx * offset).rounded(.down)), y = Int((cy + ny * offset).rounded(.down))
                if let v = pixels.value(x: x, y: y, channel: channel) { sum += v; n += 1 }
            }
            guard n > 0 else { continue }
            samples.append(Sample(id: i, distance: length * t, value: sum / Double(n)))
        }
        return LineProfile(samples: samples, width: w, channel: channel)
    }

    var minValue: Double { samples.map(\.value).min() ?? 0 }
    var maxValue: Double { samples.map(\.value).max() ?? 0 }
    var meanValue: Double { samples.isEmpty ? 0 : samples.map(\.value).reduce(0, +) / Double(samples.count) }

    func table(nmPerPixel: CGSize?, separator: String) -> String {
        var text = nmPerPixel == nil ? "distance_px\(separator)gray_value\n" : "distance_px\(separator)distance_um\(separator)gray_value\n"
        for s in samples {
            if let nm = nmPerPixel {
                text += String(format: "%.1f\(separator)%.4f\(separator)%.1f\n", s.distance, s.distance * nm.width / 1000, s.value)
            } else {
                text += String(format: "%.1f\(separator)%.1f\n", s.distance, s.value)
            }
        }
        return text
    }
}

/// What a profile plot follows: the image and line of one canvas, the line
/// width and channel the user chose, and whether the plot window is live.
@Observable @MainActor final class ProfilePlotModel {
    var image: NSImage?
    var line: (CGPoint, CGPoint)?
    var width = 1
    var channel: ProfileChannel = .mean
    /// Live follows the line as it is drawn; off keeps the plot as it was.
    var live = true
    var profile: LineProfile?
    var nmPerPixel: CGSize?
    var title = "Plot"
    /// The region of interest; the profile covers only the part of the line inside it.
    var roi: CGRect?
    /// Whether the region cut the line short.
    var clipped = false

    func follow(image: NSImage, line: (CGPoint, CGPoint), nmPerPixel: CGSize?, roi: CGRect?) {
        self.image = image
        self.line = line
        self.nmPerPixel = nmPerPixel
        self.roi = roi
        if live { recompute() }
    }

    func recompute() {
        guard let image, let line else { profile = nil; return }
        let segment = ProfilePlotModel.clip(line, to: roi)
        clipped = segment.map { $0.0 != line.0 || $0.1 != line.1 } ?? true
        guard let segment else { profile = nil; return }
        profile = LineProfile.sample(image, from: segment.0, to: segment.1, width: width, channel: channel)
    }

    /// The part of a line inside a rectangle (Liang–Barsky), or nil when none is.
    static func clip(_ line: (CGPoint, CGPoint), to rect: CGRect?) -> (CGPoint, CGPoint)? {
        guard let rect else { return line }
        let dx = line.1.x - line.0.x, dy = line.1.y - line.0.y
        var t0 = 0.0, t1 = 1.0
        for (p, q) in [(-dx, line.0.x - rect.minX), (dx, rect.maxX - line.0.x), (-dy, line.0.y - rect.minY), (dy, rect.maxY - line.0.y)] {
            if p == 0 { if q < 0 { return nil } else { continue } }
            let t = q / p
            if p < 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
            if t0 > t1 { return nil }
        }
        return (CGPoint(x: line.0.x + t0 * dx, y: line.0.y + t0 * dy), CGPoint(x: line.0.x + t1 * dx, y: line.0.y + t1 * dy))
    }

    var lengthText: String {
        guard let line else { return "" }
        let segment = ProfilePlotModel.clip(line, to: roi) ?? line
        let px = hypot(segment.1.x - segment.0.x, segment.1.y - segment.0.y)
        if let nm = nmPerPixel { return String(format: "%.0f px (%.2f µm)", px, px * nm.width / 1000) }
        return String(format: "%.0f px", px)
    }
}

/// The strip under the image: a small plot, the line's length, width and
/// channel, and the way to the full plot window.
struct LineProfileView: View {
    let image: NSImage
    let line: (CGPoint, CGPoint)
    let nmPerPixel: CGSize?
    let plot: ProfilePlotModel
    let title: String
    var roi: CGRect? = nil

    var body: some View {
        @Bindable var plot = plot
        VStack(alignment: .leading, spacing: 4) {
            if let profile = plot.profile {
                ProfileChart(profile: profile, nmPerPixel: nmPerPixel, compact: true)
                    .frame(height: 150)
                Text("\(profile.samples.count) samples over \(plot.lengthText)\(plot.clipped ? " inside the ROI" : ""); min \(Int(profile.minValue)), max \(Int(profile.maxValue)), mean \(Int(profile.meanValue))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: Spacing.controls) {
                    WidthSlider(width: $plot.width)
                    // Label and picker apart, so the form does not spread them over the row.
                    Text("Channel").foregroundStyle(.secondary)
                    Picker("", selection: $plot.channel) {
                        ForEach(ProfileChannel.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Which colour channel of the result image to read; Mean averages red, green and blue")
                    Spacer()
                    Button("Copy Values") { copy(profile) }
                        .fixedSize()
                        .help("Copy the profile as tab-separated text for a spreadsheet")
                    Button("Plot…") { ProfilePlotWindows.shared.show(plot, title: title) }
                        .fixedSize()
                        .help("Open the profile in its own window, with the list of values")
                }
                .controlSize(.small)
            } else if plot.clipped {
                Text("The line lies outside the region of interest").foregroundStyle(.secondary)
            } else {
                Text("Could not read the image pixels").foregroundStyle(.secondary)
            }
        }
        .onChange(of: [line.0.x, line.0.y, line.1.x, line.1.y, roi?.minX ?? -1, roi?.minY ?? -1, roi?.width ?? -1, roi?.height ?? -1], initial: true) { _, _ in
            plot.title = title
            plot.follow(image: image, line: line, nmPerPixel: nmPerPixel, roi: roi)
        }
        .onChange(of: image) { _, now in plot.follow(image: now, line: line, nmPerPixel: nmPerPixel, roi: roi) }
        .onChange(of: plot.width) { _, _ in plot.recompute() }
        .onChange(of: plot.channel) { _, _ in plot.recompute() }
    }

    private func copy(_ profile: LineProfile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(profile.table(nmPerPixel: nmPerPixel, separator: "\t"), forType: .string)
    }
}

/// The averaging width as a slider with its value, 1–100 px.
struct WidthSlider: View {
    @Binding var width: Int

    var body: some View {
        HStack(spacing: 6) {
            Text("Width")
            Slider(value: Binding(get: { Double(width) }, set: { width = Int($0.rounded()) }), in: 1...100)
                .frame(width: 120)
            Text("\(width) px").monospacedDigit().frame(width: 44, alignment: .leading)
        }
        .help("Average the profile across this many pixels across the line, as Fiji's line width does")
    }
}

/// The plot itself, drawn as Fiji draws it: black line on white, framed
/// axes, "Distance (pixels)" against "Gray Value".
struct ProfileChart: View {
    let profile: LineProfile
    let nmPerPixel: CGSize?
    var compact = false
    var inMicrons = false

    var body: some View {
        let top = niceCeiling(profile.maxValue)
        let bottom = compact ? 0 : niceFloor(profile.minValue, below: top)
        Chart(profile.samples) { s in
            AreaMark(x: .value("Distance", distance(s.distance)), yStart: .value("Floor", bottom), yEnd: .value("Gray Value", s.value))
                .foregroundStyle(LinearGradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Distance", distance(s.distance)), y: .value("Gray Value", s.value))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: compact ? 1 : 1.5))
                .interpolationMethod(.monotone)
        }
        .chartXAxisLabel(inMicrons ? "Distance (µm)" : "Distance (pixels)", alignment: .center)
        .chartYAxisLabel("Gray value", position: .leading, alignment: .center)
        .chartYScale(domain: bottom...top)
        .chartXScale(domain: 0...max(distance(profile.samples.last?.distance ?? 1), 1e-6))
        .chartXAxis {
            AxisMarks(position: .bottom, values: .automatic(desiredCount: compact ? 5 : 8)) {
                AxisGridLine().foregroundStyle(.quaternary)
                AxisTick(length: 4).foregroundStyle(.tertiary)
                AxisValueLabel().foregroundStyle(.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: compact ? 4 : 7)) {
                AxisGridLine().foregroundStyle(.quaternary)
                AxisTick(length: 4).foregroundStyle(.tertiary)
                AxisValueLabel().foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .chartPlotStyle {
            $0.background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
              .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
        }
        .padding(compact ? 4 : 12)
    }

    private func distance(_ px: Double) -> Double {
        if inMicrons, let nm = nmPerPixel { return px * nm.width / 1000 }
        return px
    }

    /// A round lower bound a little below the data (0 when the data starts near 0).
    private func niceFloor(_ v: Double, below top: Double) -> Double {
        guard v > 0, top > v else { return 0 }
        let span = top - v
        guard v > span * 0.25 else { return 0 }
        let magnitude = pow(10, floor(log10(max(span, 1))))
        return max(floor((v - span * 0.04) / magnitude) * magnitude, 0)
    }

    /// A round upper bound a little above the data, so peaks do not touch the frame.
    private func niceCeiling(_ v: Double) -> Double {
        guard v > 0 else { return 1 }
        let raised = v * 1.04
        let magnitude = pow(10, floor(log10(raised)))
        for step in [1.0, 1.2, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0] where step * magnitude >= raised { return step * magnitude }
        return 10 * magnitude
    }
}

/// The plot window: Fiji's "Plot of …" with List, Copy, Save and Live.
struct ProfilePlotWindow: View {
    let plot: ProfilePlotModel
    @State private var showList = false
    @State private var inMicrons = false

    var body: some View {
        @Bindable var plot = plot
        VStack(spacing: 0) {
            if let profile = plot.profile {
                // The same header as a job page: a section title, then the numbers as stats.
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Profile")
                    HStack(alignment: .top, spacing: 28) {
                        Stat(title: "Samples", value: "\(profile.samples.count)")
                        Stat(title: "Min", value: String(format: "%.0f", profile.minValue))
                        Stat(title: "Max", value: String(format: "%.0f", profile.maxValue))
                        Stat(title: "Mean", value: String(format: "%.1f", profile.meanValue))
                        Stat(title: "Length", value: plot.lengthText)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(plot.clipped ? "Inside the ROI" : "Whole line").font(.caption).foregroundStyle(.secondary)
                            Text("\(profile.width) px wide · \(profile.channel.rawValue.lowercased())").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
                HSplitView {
                    ProfileChart(profile: profile, nmPerPixel: plot.nmPerPixel, inMicrons: inMicrons && plot.nmPerPixel != nil)
                        .frame(minWidth: 560, minHeight: 420)
                        .padding(.horizontal, 4)
                    if showList {
                        ProfileList(profile: profile, nmPerPixel: plot.nmPerPixel)
                            .frame(minWidth: plot.nmPerPixel == nil ? 200 : 290, idealWidth: 300)
                    }
                }
            } else {
                ContentUnavailableView("No profile", systemImage: "chart.xyaxis.line",
                                       description: Text("Draw a line on the result image with the line tool."))
                    .frame(minWidth: 640, minHeight: 420)
            }
            Divider()
            // The run bar's look: controls on a bar, the live switch on the right.
            HStack(spacing: Spacing.controls) {
                Toggle("List", isOn: $showList).toggleStyle(.button)
                    .help("Show the values as a table beside the plot")
                Button("Copy") { copy() }.disabled(plot.profile == nil)
                    .help("Copy the values as tab-separated text")
                Button("Save…") { save() }.disabled(plot.profile == nil)
                    .help("Save the values as a CSV file")
                Divider().frame(height: 16)
                WidthSlider(width: $plot.width)
                Picker("", selection: $plot.channel) {
                    ForEach(ProfileChannel.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                if plot.nmPerPixel != nil {
                    Toggle("µm", isOn: $inMicrons).toggleStyle(.button)
                        .help("Show the distance in micrometres instead of pixels")
                }
                Spacer()
                Toggle("Live", isOn: $plot.live).toggleStyle(.button)
                    .tint(plot.live ? .accentColor : nil)
                    .help("Follow the line as it is drawn; off keeps this plot while you draw another")
            }
            .controlSize(.small)
            .padding(.horizontal, Spacing.bar).padding(.vertical, 10)
            .background(.bar)
        }
        .onChange(of: plot.width) { _, _ in plot.recompute() }
        .onChange(of: plot.channel) { _, _ in plot.recompute() }
        .onChange(of: plot.live) { _, now in if now { plot.recompute() } }
    }

    private func copy() {
        guard let profile = plot.profile else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(profile.table(nmPerPixel: plot.nmPerPixel, separator: "\t"), forType: .string)
    }

    private func save() {
        guard let profile = plot.profile else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = plot.title.replacingOccurrences(of: "Plot of ", with: "") + "-profile.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? profile.table(nmPerPixel: plot.nmPerPixel, separator: ",").write(to: url, atomically: true, encoding: .utf8)
    }
}

/// The values as a table, like Fiji's List.
struct ProfileList: View {
    let profile: LineProfile
    let nmPerPixel: CGSize?

    var body: some View {
        Table(profile.samples) {
            TableColumn("X (px)") { Text(String(format: "%.1f", $0.distance)).monospacedDigit() }.width(min: 60, ideal: 70)
            TableColumn(nmPerPixel == nil ? "" : "X (µm)") { s in
                Text(nmPerPixel.map { String(format: "%.3f", s.distance * $0.width / 1000) } ?? "").monospacedDigit()
            }.width(min: nmPerPixel == nil ? 0 : 60, ideal: nmPerPixel == nil ? 0 : 70)
            TableColumn("Y") { Text(String(format: "%.1f", $0.value)).monospacedDigit() }.width(min: 70, ideal: 90)
        }
        .font(.system(.caption, design: .monospaced))
    }
}

/// One plot window per canvas; a second Plot… brings it forward.
@MainActor final class ProfilePlotWindows {
    static let shared = ProfilePlotWindows()
    private var windows: [ObjectIdentifier: NSWindow] = [:]

    func show(_ plot: ProfilePlotModel, title: String) {
        let key = ObjectIdentifier(plot)
        if let w = windows[key] { w.title = "Plot of \(title)"; w.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: ProfilePlotWindow(plot: plot))
        let window = NSWindow(contentViewController: host)
        window.title = "Plot of \(title)"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 880, height: 660))
        window.center()
        window.isReleasedWhenClosed = false
        windows[key] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windows[key] = nil }
        }
        window.makeKeyAndOrderFront(nil)
    }
}
