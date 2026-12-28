import SwiftUI

/// The top of Output options: the projection as a check box, the formats
/// the result files are kept in, and the names they will get.
struct OutputFilesBox: View {
    @Environment(EngineModel.self) private var model
    let config: SimparmNode

    var body: some View {
        @Bindable var model = model
        let stem = (model.config?.descendant(named: "Basename")?.value).map { (EngineModel.stem(of: $0) as NSString).lastPathComponent } ?? "<input>"
        let tag = EngineModel.resolutionTag(model.nmPerPixel(of: config))
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                Text("Localised render").gridColumnAlignment(.trailing)
                HStack(spacing: 14) {
                    Toggle("PNG", isOn: $model.saveRenderPNG)
                    Toggle("TIFF", isOn: $model.saveRenderTIFF)
                    Text("\(stem)\(tag)_loc.\(model.saveRenderPNG ? "png" : "tif")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            GridRow {
                Text("Projection").gridColumnAlignment(.trailing)
                HStack(spacing: 14) {
                    Toggle("Maximum intensity projection", isOn: Binding(get: { model.projectionEnabled }, set: { model.setProjectionEnabled($0) }))
                    if model.projectionEnabled {
                        Toggle("TIFF", isOn: $model.saveProjectionTIFF)
                        Toggle("PNG", isOn: $model.saveProjectionPNG)
                        Text("\(stem)_MIP.\(model.saveProjectionTIFF ? "tif" : "png")")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .toggleStyle(.checkbox)
        .help("The render is named after the input file, its pixel size and _loc; the projection after the input file and _MIP. A projection can also be built after the run, on the job's tab.")
    }
}

/// Scroll through the frames of the input stack before running.
struct StackPreviewView: View {
    let path: String
    @State private var info: StackReader.Info?
    @State private var frame = 0
    @State private var image: NSImage?
    @State private var error: String?
    @State private var loading = false
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let info {
                if let image {
                    ZoomableImageView(image: image, plotTitle: "frame \(frame + 1)", height: 360)
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }.frame(height: 120)
                }
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(frame) }, set: { frame = Int($0.rounded()) }), in: 0...Double(max(info.frames - 1, 0)))
                    Stepper("", value: $frame, in: 0...max(info.frames - 1, 0)).labelsHidden()
                    Text("Frame \(frame + 1) of \(info.frames)").monospacedDigit().frame(width: 150, alignment: .trailing)
                }
                .controlSize(.small)
                Text("\(info.width) × \(info.height) px, \(info.bits)-bit. Brightness is stretched per frame; the engine reads the raw values.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the stack…").foregroundStyle(.secondary) }
            }
        }
        .task(id: path) { await load() }
        .onChange(of: frame) { _, _ in loadFrame() }
    }

    private func load() async {
        info = nil; image = nil; error = nil; frame = 0
        do {
            let i = try await StackReader.info(of: path)
            info = i
            loadFrame()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadFrame() {
        guard let info else { return }
        loadTask?.cancel()
        let index = frame
        loadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))   // coalesce slider moves
            guard !Task.isCancelled else { return }
            if let img = try? await StackReader.frame(index, of: path, info: info), !Task.isCancelled { image = img }
        }
    }
}

/// A projection shown with the region and line tools, or the way to build one.
struct ProjectionSection: View {
    @Environment(EngineModel.self) private var model
    let image: EngineModel.JobImage?
    let key: String
    let title: String
    let roi: Binding<CGRect?>
    var nmPerPixel: CGSize?
    var onRerunROI: (() -> Void)?
    var build: () -> Void

    var body: some View {
        if let image, let nsImage = image.image {
            ZoomableImageView(image: nsImage, roi: roi, nmPerPixel: nmPerPixel, onRerunROI: onRerunROI, plotTitle: "\(title) projection")
            HStack(spacing: Spacing.controls) {
                Text(image.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Open in Preview") { NSWorkspace.shared.open(URL(fileURLWithPath: image.path)) }
                    .controlSize(.small)
            }
            .padding(.vertical, Spacing.rowInset)
        } else if let progress = model.projectionProgress[key] {
            HStack(spacing: Spacing.controls) {
                ProgressView(value: progress).frame(maxWidth: 300)
                Text("Reading the stack… \(Int(progress * 100)) %").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        } else {
            HStack(spacing: Spacing.controls) {
                Button("Build Projection from the Stack", action: build)
                Text("Reads the input stack once more; the localizations are not run again.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
