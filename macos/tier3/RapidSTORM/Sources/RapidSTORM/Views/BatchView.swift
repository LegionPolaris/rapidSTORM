import SwiftUI
import UniformTypeIdentifiers

/// Batch localization: a list of image stacks run with the current job
/// options, a few at a time.
struct BatchView: View {
    @Environment(EngineModel.self) private var model
    @State private var files: [URL] = []
    @State private var concurrency = 2
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Each file is run as its own job with the job options as they are now (the input file and output basename follow the file). Drop image stacks here or add them.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                if files.isEmpty {
                    Text("No files yet").foregroundStyle(.tertiary)
                }
                ForEach(files, id: \.self) { url in
                    HStack {
                        Image(systemName: "doc")
                        Text(url.lastPathComponent)
                        Spacer()
                        Text(url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button { files.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                    }
                }
            }
            .frame(minHeight: 160)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in add(url) }
                    }
                }
                return !providers.isEmpty
            }
            .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2) } }
            HStack(spacing: Spacing.controls) {
                Button("Add Files…") { addFiles() }
                Button("Clear") { files.removeAll() }.disabled(files.isEmpty)
                Spacer()
                Stepper("Jobs at a time: \(concurrency)", value: $concurrency, in: 1...8)
            }
            Divider()
            if let batch = model.batch {
                HStack(spacing: Spacing.controls) {
                    ProgressView(value: Double(batch.done.count), total: Double(batch.total))
                    Text("\(batch.done.count) of \(batch.total) done, \(batch.running.count) running")
                        .font(.caption).monospacedDigit()
                    Button("Cancel Remaining") { model.cancelBatch() }
                        .disabled(batch.queue.isEmpty && batch.starting == nil)
                }
            } else {
                HStack {
                    Spacer()
                    Button("Start Batch") {
                        model.startBatch(files: files, concurrency: concurrency)
                        files.removeAll()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(files.isEmpty || model.config == nil)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 360)
    }

    private func add(_ url: URL) {
        let ext = url.lastPathComponent.lowercased()
        guard ["tif", "tiff", "sif", "stk", "ome.tif"].contains(where: { ext.hasSuffix("." + $0) }), !files.contains(url) else { return }
        files.append(url)
    }

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.tiff, UTType(filenameExtension: "sif") ?? .data, UTType(filenameExtension: "stk") ?? .data]
        panel.message = "Choose the image stacks to localize."
        if panel.runModal() == .OK { for url in panel.urls { add(url) } }
    }
}
