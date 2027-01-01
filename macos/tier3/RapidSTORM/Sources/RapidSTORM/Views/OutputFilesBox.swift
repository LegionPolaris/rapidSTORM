import SwiftUI

/// The top of Output options: every file a run writes, in one place. The
/// render and the projection each have a name (without extension) and the
/// formats they are kept in; the localizations table and the settings follow
/// the same stem. The engine's own "Save image to", "Write localizations to"
/// and the like are hidden further down, as this box stands in for them.
struct OutputFilesBox: View {
    @Environment(EngineModel.self) private var model
    let config: SimparmNode
    @State private var renderDraft = ""
    @State private var projectionDraft = ""
    @FocusState private var focus: Field?
    private enum Field { case render, projection }

    private var render: SimparmNode? { model.imageOutput(of: config)?.child("ToFile") }
    private var projection: SimparmNode? { model.projectionOutput?.child("ToFile") }

    var body: some View {
        @Bindable var model = model
        let planned = model.plannedNames(of: config)
        let table = model.tableOutput(of: config)?.child("ToFile")?.value.flatMap { $0.isEmpty ? nil : $0 } ?? planned?.table
        let settings = config.descendant(named: "SaveConfigFile")?.value.flatMap { $0.isEmpty ? nil : $0 } ?? planned?.settings
        let enabled = model.projectionEnabled
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Localised render").gridColumnAlignment(.trailing)
                    nameRow(draft: $renderDraft, node: render, field: .render, ext: "png",
                            placeholder: planned.map { shortName($0.render) } ?? "Choose an input file first")
                    formats(png: $model.saveRenderPNG, tiff: $model.saveRenderTIFF)
                }
                GridRow {
                    Toggle("Projection", isOn: Binding(get: { enabled }, set: { model.setProjectionEnabled($0) }))
                        .gridColumnAlignment(.trailing)
                        .help("Also write the maximum-intensity projection of the stack (the brightest value of each camera pixel over all frames)")
                    nameRow(draft: $projectionDraft, node: enabled ? projection : nil, field: .projection, ext: "tif",
                            placeholder: planned.map { shortName($0.projection) } ?? "")
                        .disabled(!enabled)
                    formats(png: $model.saveProjectionPNG, tiff: $model.saveProjectionTIFF)
                        .disabled(!enabled)
                }
                GridRow {
                    Text("Localisations").gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                    Text(table ?? "–").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .gridCellColumns(2)
                }
                GridRow {
                    Text("Settings").gridColumnAlignment(.trailing).foregroundStyle(.secondary)
                    Text(settings ?? "–").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .gridCellColumns(2)
                }
            }
            .toggleStyle(.checkbox)
            Text("Names follow the input file, the minimum localization strength (_minloc=) and the render's pixel size. Type or choose a name to use your own.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { sync() }
        .onChange(of: render?.value) { _, _ in sync() }
        .onChange(of: projection?.value) { _, _ in sync() }
        .onChange(of: focus) { was, _ in
            if was == .render { commit(render, renderDraft, ext: "png") }
            if was == .projection { commit(projection, projectionDraft, ext: "tif") }
        }
    }

    private func nameRow(draft: Binding<String>, node: SimparmNode?, field: Field, ext: String, placeholder: String) -> some View {
        HStack(spacing: Spacing.controls) {
            TextField("", text: draft, prompt: Text(placeholder))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .lineLimit(1)
                .frame(minWidth: 260, maxWidth: 440)
                .focused($focus, equals: field)
                .onSubmit { commit(node, draft.wrappedValue, ext: ext) }
                .disabled(node == nil)
                .help("The file's name without its extension, written beside the other outputs; a full path goes elsewhere; empty for the automatic name")
            Button("Choose…") { choose(node, ext: ext) }
                .disabled(node == nil)
            if let node, model.userNamedFiles.contains(node.path.joined(separator: "/")) {
                Button { model.resetName(of: node) } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Back to the automatic name")
            }
        }
    }

    private func formats(png: Binding<Bool>, tiff: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            Toggle("PNG", isOn: png)
            Toggle("TIFF", isOn: tiff)
        }
        .help("The formats the file is kept in; at least one")
    }

    private func withoutExtension(_ path: String) -> String { (path as NSString).deletingPathExtension }

    /// The file's name alone: the folder is the input's, shown under Input options.
    private func shortName(_ path: String) -> String { withoutExtension((path as NSString).lastPathComponent) }

    private func sync() {
        if focus != .render { renderDraft = shortName(render?.value ?? "") }
        if focus != .projection { projectionDraft = shortName(projection?.value ?? "") }
    }

    private func commit(_ node: SimparmNode?, _ text: String, ext: String) {
        guard let node else { return }
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard typed != shortName(node.value ?? "") else { return }
        if typed.isEmpty {
            model.resetName(of: node)
        } else if typed.contains("/") {
            model.set(node, to: withoutExtension(typed) + "." + ext)
        } else {
            let current = node.value ?? "", basename = config.descendant(named: "Basename")?.value ?? ""
            let folder = (current.contains("/") ? current : basename) as NSString
            model.set(node, to: folder.deletingLastPathComponent + "/" + withoutExtension(typed) + "." + ext)
        }
    }

    private func choose(_ node: SimparmNode?, ext: String) {
        guard let node else { return }
        let panel = NSSavePanel()
        let current = node.value ?? ""
        panel.nameFieldStringValue = withoutExtension((current as NSString).lastPathComponent)
        if current.contains("/") { panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent() }
        panel.message = "Choose where the file goes; its name gets .\(ext) and the formats ticked."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = withoutExtension(url.path) + "." + ext
        model.set(node, to: path)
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
