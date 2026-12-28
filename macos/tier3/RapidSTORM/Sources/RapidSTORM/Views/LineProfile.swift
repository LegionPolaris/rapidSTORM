import AppKit
import Charts
import SwiftUI

/// Brightness along a line drawn on the result image, one sample per
/// image pixel of length, from the rendered picture.
struct LineProfile {
    struct Sample: Identifiable {
        let id: Int
        let distance: Double   // along the line, in image pixels
        let value: Double      // 0–255 mean of red, green and blue
    }

    let samples: [Sample]

    static func sample(_ image: NSImage, from a: CGPoint, to b: CGPoint) -> LineProfile? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0 else { return nil }
        // Draw into a known 8-bit RGBA layout, whatever the source's format.
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              ctx.data != nil else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = ctx.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let length = hypot(b.x - a.x, b.y - a.y)
        let count = max(Int(length.rounded()), 1)
        var samples: [Sample] = []
        samples.reserveCapacity(count + 1)
        for i in 0...count {
            let t = Double(i) / Double(count)
            let x = Int((a.x + (b.x - a.x) * t).rounded(.down)), yTop = Int((a.y + (b.y - a.y) * t).rounded(.down))
            guard x >= 0, x < width, yTop >= 0, yTop < height else { continue }
            let y = height - 1 - yTop   // the image's origin is top left, CoreGraphics' bottom left
            let o = (y * width + x) * 4
            let v = (Double(bytes[o]) + Double(bytes[o + 1]) + Double(bytes[o + 2])) / 3
            samples.append(Sample(id: i, distance: length * t, value: v))
        }
        return LineProfile(samples: samples)
    }

    func tsv(nmPerPixel: CGSize?) -> String {
        var text = nmPerPixel == nil ? "distance_px\tbrightness\n" : "distance_px\tdistance_nm\tbrightness\n"
        for s in samples {
            if let nm = nmPerPixel {
                text += String(format: "%.1f\t%.1f\t%.1f\n", s.distance, s.distance * nm.width, s.value)
            } else {
                text += String(format: "%.1f\t%.1f\n", s.distance, s.value)
            }
        }
        return text
    }
}

/// The profile chart under the image, with the line's length and a copy button.
struct LineProfileView: View {
    let image: NSImage
    let line: (CGPoint, CGPoint)
    let nmPerPixel: CGSize?

    var body: some View {
        let profile = LineProfile.sample(image, from: line.0, to: line.1)
        VStack(alignment: .leading, spacing: 4) {
            if let profile {
                Chart(profile.samples) { s in
                    LineMark(x: .value("Distance", distance(s.distance)), y: .value("Brightness", s.value))
                        .interpolationMethod(.monotone)
                }
                .chartXAxisLabel(nmPerPixel == nil ? "Distance (px)" : "Distance (µm)")
                .chartYAxisLabel("Brightness")
                .chartYScale(domain: 0...255)
                .frame(height: 140)
                HStack {
                    Text("Profile: \(profile.samples.count) samples over \(lengthText)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Values") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(profile.tsv(nmPerPixel: nmPerPixel), forType: .string)
                    }
                    .controlSize(.small)
                    .help("Copy the profile as tab-separated text for a spreadsheet")
                }
            } else {
                Text("Could not read the image pixels").foregroundStyle(.secondary)
            }
        }
    }

    private func distance(_ px: Double) -> Double {
        if let nm = nmPerPixel { return px * nm.width / 1000 }
        return px
    }

    private var lengthText: String {
        let px = hypot(line.1.x - line.0.x, line.1.y - line.0.y)
        if let nm = nmPerPixel { return String(format: "%.0f px (%.2f µm)", px, px * nm.width / 1000) }
        return String(format: "%.0f px", px)
    }
}
