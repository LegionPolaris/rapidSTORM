import AppKit
import SwiftUI

/// A result image the user can zoom and pan: pinch or ⌘-scroll to zoom,
/// drag or scroll to pan, double-click to toggle between fit and 1:1.
/// Pixels stay sharp when magnified, as the picture is a histogram.
/// With the ROI tool on (or shift held), a drag draws a region of interest.
struct ZoomableImageView: View {
    let image: NSImage
    /// The region of interest in image pixels, origin top left; nil for none.
    var roi: Binding<CGRect?>? = nil
    /// Nanometres per image pixel, for the size readout.
    var nmPerPixel: CGSize? = nil
    /// Offered as a button when set: run the job again on the region only.
    var onRerunROI: (() -> Void)? = nil
    @State private var controller = ZoomController()
    @State private var zoom: CGFloat = 1
    @State private var drawingROI = false

    var body: some View {
        VStack(spacing: 6) {
            ZoomableImageCanvas(image: image, controller: controller, zoom: $zoom,
                                roi: roi ?? .constant(nil), drawMode: drawingROI && roi != nil)
                .frame(maxWidth: .infinity)
                .frame(height: 560)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 8) {
                Text("\(pixelSize.width, specifier: "%.0f") × \(pixelSize.height, specifier: "%.0f") px")
                    .font(.caption).foregroundStyle(.secondary)
                if let rect = roi?.wrappedValue {
                    Text(roiText(rect)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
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
            if let roi {
                HStack(spacing: 8) {
                    Toggle(isOn: $drawingROI) { Label("ROI", systemImage: "rectangle.dashed") }
                        .toggleStyle(.button)
                        .help("Drag on the image to draw a region of interest (or hold ⇧ while dragging)")
                    Button("Zoom to ROI") { if let r = roi.wrappedValue { controller.zoom(to: r) } }
                        .disabled(roi.wrappedValue == nil)
                        .help("Fill the view with the region")
                    Button("Clear") { roi.wrappedValue = nil }
                        .disabled(roi.wrappedValue == nil)
                    if let onRerunROI {
                        Button("Re-run on ROI") { onRerunROI() }
                            .disabled(roi.wrappedValue == nil)
                            .help("Run this job again with an expression filter that keeps only localizations inside the region, as a new job")
                    }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    private var pixelSize: CGSize {
        guard let rep = image.representations.first else { return image.size }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }

    private func roiText(_ r: CGRect) -> String {
        var text = String(format: "ROI %.0f × %.0f px at %.0f, %.0f", r.width, r.height, r.minX, r.minY)
        if let nm = nmPerPixel {
            text += String(format: " (%.2f × %.2f µm)", r.width * nm.width / 1000, r.height * nm.height / 1000)
        }
        return text
    }
}

/// Hands the toolbar buttons a way to reach the scroll view.
@MainActor final class ZoomController {
    weak var scrollView: NSScrollView?

    func fit() {
        guard let sv = scrollView, let doc = sv.documentView else { return }
        sv.magnify(toFit: doc.bounds)
    }

    /// Fill the view with a rectangle of the image, with a little margin.
    func zoom(to rect: CGRect) {
        guard let sv = scrollView else { return }
        let margin = max(rect.width, rect.height) * 0.05
        sv.magnify(toFit: rect.insetBy(dx: -margin, dy: -margin))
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
    @Binding var roi: CGRect?
    var drawMode: Bool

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
        canvas.onROIChanged = { [coordinator = context.coordinator] rect in coordinator.roi.wrappedValue = rect }
        context.coordinator.observe(sv)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let canvas = sv.documentView as? ImageCanvas else { return }
        context.coordinator.roi = $roi
        let changedSize = canvas.setImage(image)
        if canvas.roi != roi { canvas.roi = roi }
        canvas.drawMode = drawMode
        if context.coordinator.needsInitialFit || changedSize {
            context.coordinator.needsInitialFit = false
            (sv as? FittingScrollView)?.fitWhenLaidOut()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(zoom: $zoom, roi: $roi) }

    @MainActor final class Coordinator {
        var zoom: Binding<CGFloat>
        var roi: Binding<CGRect?>
        var needsInitialFit = true
        private var tokens: [NSObjectProtocol] = []

        init(zoom: Binding<CGFloat>, roi: Binding<CGRect?>) { self.zoom = zoom; self.roi = roi }

        func observe(_ sv: NSScrollView) {
            sv.contentView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            for name in [NSView.boundsDidChangeNotification, NSScrollView.didEndLiveMagnifyNotification] {
                tokens.append(center.addObserver(forName: name, object: name == NSView.boundsDidChangeNotification ? sv.contentView : sv, queue: .main) { [weak self, weak sv] _ in
                    MainActor.assumeIsolated {
                        guard let self, let sv else { return }
                        if abs(self.zoom.wrappedValue - sv.magnification) > 0.001 { self.zoom.wrappedValue = sv.magnification }
                        (sv.documentView as? ImageCanvas)?.needsDisplay = true   // the ROI stroke keeps its screen width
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

/// Draws the image at one point per pixel, without smoothing, with the
/// region of interest on top.
final class ImageCanvas: NSView {
    private var image: NSImage?
    private var pixelSize: CGSize = .zero
    /// In image pixels, origin top left (the view is flipped, so view = pixel coordinates).
    var roi: CGRect? { didSet { needsDisplay = true } }
    var drawMode = false { didSet { if drawMode != oldValue { window?.invalidateCursorRects(for: self) } } }
    var onROIChanged: ((CGRect?) -> Void)?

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

    override func resetCursorRects() {
        if drawMode { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        dirtyRect.fill()
        guard let image else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
        guard let roi else { return }
        // Dim everything outside the region, then outline it one screen pixel wide.
        let outside = NSBezierPath(rect: bounds)
        outside.appendRect(roi)
        outside.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        outside.fill()
        let magnification = enclosingScrollView?.magnification ?? 1
        let outline = NSBezierPath(rect: roi)
        outline.lineWidth = 1 / magnification
        NSColor.black.withAlphaComponent(0.6).setStroke()
        outline.lineWidth = 3 / magnification
        outline.stroke()
        NSColor.systemYellow.setStroke()
        outline.lineWidth = 1 / magnification
        outline.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let sv = enclosingScrollView else { return }
        if event.clickCount == 2 {
            if abs(sv.magnification - 1) < 0.01 { sv.magnify(toFit: bounds) } else { sv.setMagnification(1, centeredAt: convert(event.locationInWindow, from: nil)) }
            return
        }
        if drawMode || event.modifierFlags.contains(.shift) {
            drawROI(from: event)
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

    /// Drag out a rectangle in image pixels; a click without a drag clears it.
    private func drawROI(from event: NSEvent) {
        let start = clamp(convert(event.locationInWindow, from: nil))
        var rect: CGRect? = nil
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            let p = clamp(convert(e.locationInWindow, from: nil))
            let r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            rect = r.integral
            roi = rect
        }
        if let r = rect, r.width < 2 || r.height < 2 { rect = nil }
        roi = rect
        onROIChanged?(rect)
    }

    private func clamp(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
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
