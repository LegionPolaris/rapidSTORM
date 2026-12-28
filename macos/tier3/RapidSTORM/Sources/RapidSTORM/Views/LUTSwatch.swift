import AppKit
import SwiftUI

/// Small gradient pictures of the engine's colour schemes, keyed by the
/// scheme's protocol name, for the colour-scheme picker.
enum LUTSwatch {
    private static let stops: [String: [(Double, Double, Double)]] = [
        "BlackRedYellowWhite": [(0,0,0), (1,0,0), (1,1,0), (1,1,1)],
        "BlackWhite": [(0,0,0), (1,1,1)],
        "Viridis": [(68,1,84), (65,68,135), (42,120,142), (34,168,132), (122,209,81), (253,231,37)].map { ($0.0/255, $0.1/255, $0.2/255) },
        "Inferno": [(0,0,4), (66,10,104), (147,38,103), (221,81,58), (252,165,10), (252,255,164)].map { ($0.0/255, $0.1/255, $0.2/255) },
        "Magma": [(0,0,4), (59,15,112), (140,41,129), (222,73,104), (254,159,109), (252,253,191)].map { ($0.0/255, $0.1/255, $0.2/255) },
        "Fire": [(0,0,0), (49,0,165), (146,0,210), (207,14,64), (255,117,0), (255,205,0), (255,255,98), (255,255,255)].map { ($0.0/255, $0.1/255, $0.2/255) },
        "Ice": [(0,156,140), (0,196,176), (50,171,234), (134,107,250), (217,92,245), (250,93,202), (250,47,106), (230,0,27)].map { ($0.0/255, $0.1/255, $0.2/255) },
        "FixedHue": [(0,0,0), (1,0,0)],
        "ByCoordinate": [(1,0,0), (1,1,0), (0,1,0), (0,1,1), (0,0,1)],
    ]

    private static var cache: [String: NSImage] = [:]

    static func image(for scheme: String, size: NSSize = NSSize(width: 44, height: 11)) -> NSImage? {
        if let cached = cache[scheme] { return cached }
        guard let points = stops[scheme] else { return nil }
        let colours = points.map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
        let locations = (0..<colours.count).map { CGFloat($0) / CGFloat(max(colours.count - 1, 1)) }
        guard let gradient = NSGradient(colors: colours, atLocations: locations, colorSpace: .sRGB) else { return nil }
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            gradient.draw(in: path, angle: 0)
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        cache[scheme] = image
        return image
    }
}
