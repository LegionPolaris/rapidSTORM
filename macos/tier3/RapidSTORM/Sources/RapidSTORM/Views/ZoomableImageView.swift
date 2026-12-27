import AppKit
import SwiftUI

/// A result image the user can zoom and pan: pinch or ⌘-scroll to zoom,
/// drag or scroll to pan, double-click to toggle between fit and 1:1.
/// Pixels stay sharp when magnified, as the picture is a histogram.
struct ZoomableImageView: View {
    let image: NSImage
    @State private var controller = ZoomController()
    @State private var zoom: CGFloat = 1

    var body: some View {
        VStack(spacing: 6) {
            ZoomableImageCanvas(image: image, controller: controller, zoom: $zoom)
                .frame(maxWidth: .infinity)
                .frame(height: 560)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 8) {
                Text("\(pixelSize.width, specifier: "%.0f") × \(pixelSize.height, specifier: "%.0f") px")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(zoom * 100, specifier: "%.0f") %")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
                ControlGroup {
                    Button { controller.zoom(by: 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                        .help("Zoom out (⌘-scroll down or pinch)")
                    Button { controller.zoom(by: 2) } label: { Image(systemName: "plus.magnifyingglass") }
                        .help("Zoom in (⌘-scroll up or pinch)")
                    Button("Fit") { controller.fit() }
                        .help("Fit the whole image (double-click the image)")
                    Button("1:1") { controller.actualSize() }
                        .help("One image pixel per point")
                }
                .controlSize(.small)
            }
        }
    }

    private var pixelSize: CGSize {
        guard let rep = image.representations.first else { return image.size }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

/// Hands the toolbar buttons a way to reach the scroll view.
@MainActor final class ZoomController {
    weak var scrollView: NSScrollView?

    func fit() {
        guard let sv = scrollView, let doc = sv.documentView else { return }
        sv.magnify(toFit: doc.bounds)
    }

    func actualSize() { setMagnification(1) }

    func zoom(by factor: CGFloat) {
        guard let sv = scrollView else { return }
        setMagnification(sv.magnification * factor)
    }

    private func setMagnification(_ m: CGFloat) {
        guard let sv = scrollView else { return }
        let visible = sv.contentView.bounds
        let centre = NSPoint(x: visible.midX, y: visible.midY)
        let clamped = min(max(m, sv.minMagnification), sv.maxMagnification)
        sv.setMagnification(clamped, centeredAt: centre)
    }
}

struct ZoomableImageCanvas: NSViewRepresentable {
    let image: NSImage
    let controller: ZoomController
    @Binding var zoom: CGFloat

    func makeNSView(context: Context) -> NSScrollView {
        let canvas = ImageCanvas()
        let sv = FittingScrollView()
        sv.contentView = CenteringClipView()   // the picture sits in the middle until it is zoomed past the frame
        sv.documentView = canvas
        sv.hasHorizontalScroller = true
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.allowsMagnification = true
        sv.minMagnification = 0.05
        sv.maxMagnification = 64
        sv.backgroundColor = .black
        sv.drawsBackground = true
        sv.scrollerStyle = .overlay
        controller.scrollView = sv
        context.coordinator.observe(sv)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let canvas = sv.documentView as? ImageCanvas else { return }
        let changedSize = canvas.setImage(image)
        if context.coordinator.needsInitialFit || changedSize {
            context.coordinator.needsInitialFit = false
            (sv as? FittingScrollView)?.fitWhenLaidOut()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom) }

    @MainActor final class Coordinator {
        var zoom: Binding<CGFloat>
        var needsInitialFit = true
        private var tokens: [NSObjectProtocol] = []

        init(zoom: Binding<CGFloat>) { self.zoom = zoom }

        func observe(_ sv: NSScrollView) {
            sv.contentView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            for name in [NSView.boundsDidChangeNotification, NSScrollView.didEndLiveMagnifyNotification] {
                tokens.append(center.addObserver(forName: name, object: name == NSView.boundsDidChangeNotification ? sv.contentView : sv, queue: .main) { [weak self, weak sv] _ in
                    MainActor.assumeIsolated {
                        guard let self, let sv else { return }
                        if abs(self.zoom.wrappedValue - sv.magnification) > 0.001 { self.zoom.wrappedValue = sv.magnification }
                    }
                })
            }
        }

        deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
    }
}

/// A scroll view that fits its document once it has a real size: before the
/// first layout pass the frame is empty, and a fit then ends at the minimum
/// magnification with the picture as a sliver.
final class FittingScrollView: NSScrollView {
    private var pendingFit = false

    func fitWhenLaidOut() {
        pendingFit = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard pendingFit, let doc = documentView, contentView.bounds.width > 1, contentView.bounds.height > 1,
              doc.bounds.width > 0, doc.bounds.height > 0 else { return }
        pendingFit = false
        magnify(toFit: doc.bounds)
    }
}

/// Keeps a document smaller than the frame centred, so the picture cannot be
/// dragged around inside its frame; panning only works once it overflows.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        let frame = doc.frame
        if frame.width < rect.width { rect.origin.x = frame.minX - (rect.width - frame.width) / 2 }
        if frame.height < rect.height { rect.origin.y = frame.minY - (rect.height - frame.height) / 2 }
        return rect
    }
}

/// Draws the image at one point per pixel, without smoothing.
final class ImageCanvas: NSView {
    private var image: NSImage?
    private var pixelSize: CGSize = .zero

    override var isFlipped: Bool { true }

    /// Returns true when the pixel size changed (the view then refits).
    func setImage(_ new: NSImage) -> Bool {
        let rep = new.representations.first
        let size = rep.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? new.size
        let changed = size != pixelSize
        image = new
        pixelSize = size
        if changed { setFrameSize(size) }
        needsDisplay = true
        return changed
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        dirtyRect.fill()
        guard let image else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
    }

    override func mouseDown(with event: NSEvent) {
        guard let sv = enclosingScrollView else { return }
        if event.clickCount == 2 {
            if abs(sv.magnification - 1) < 0.01 { sv.magnify(toFit: bounds) } else { sv.setMagnification(1, centeredAt: convert(event.locationInWindow, from: nil)) }
            return
        }
        // Drag to pan.
        var last = event.locationInWindow
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            let d = NSPoint(x: e.locationInWindow.x - last.x, y: e.locationInWindow.y - last.y)
            last = e.locationInWindow
            var origin = sv.contentView.bounds.origin
            origin.x -= d.x / sv.magnification
            origin.y += d.y / sv.magnification
            sv.contentView.scroll(to: origin)
            sv.reflectScrolledClipView(sv.contentView)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let sv = enclosingScrollView, event.modifierFlags.contains(.command) else {
            super.scrollWheel(with: event)
            return
        }
        let factor = pow(1.1, event.scrollingDeltaY > 0 ? 1 : -1) as CGFloat
        let target = min(max(sv.magnification * factor, sv.minMagnification), sv.maxMagnification)
        sv.setMagnification(target, centeredAt: convert(event.locationInWindow, from: nil))
    }
}
