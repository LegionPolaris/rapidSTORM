import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A running or finished job: its progress, count and result image, then
/// the output settings the engine still lets the user change while it runs.
struct JobPage: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode
    var inOwnWindow = false

    var body: some View {
        let finished = model.isFinished(job)
        Form {
            Section {
                HStack(spacing: 24) {
                    Stat(title: "Localizations", value: model.localizationCount(of: job).map { "\($0)" } ?? "–")
                    Stat(title: "State", value: finished ? "Finished" : "Running")
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Stat(title: "Time taken",
                             value: model.elapsed(of: job, now: context.date).map(EngineModel.format(seconds:)) ?? "–")
                    }
                    if let n = job.child("ErrorCount")?.value { Stat(title: "Errors", value: n) }
                    Spacer()
                }
                if let progress = model.progress(of: job) {
                    ProgressRow(node: progress)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(model.title(of: job))
                    Button { model.jobToRename = job.name } label: { Image(systemName: "pencil") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Rename this job")
                }
            }

            if let stream = model.stream(of: job) {
                Section("Localizations per frame") {
                    LivePlotView(stream: stream)
                }
            }

            if let image = model.jobImages[job.name] {
                Section("Result image") {
                    if let nsImage = image.image {
                        ZoomableImageView(image: nsImage,
                                          roi: Binding(get: { model.rois[job.name] }, set: { model.setROI($0, of: job) }),
                                          nmPerPixel: model.nmPerPixel(of: job),
                                          onRerunROI: finished ? { model.rerunOnROI(job) } : nil,
                                          plotTitle: model.title(of: job))
                    } else {
                        Text("No image written yet").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(image.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if model.rebinning.contains(job.name) {
                            ProgressView().controlSize(.small)
                            Text("Rebuilding image from the cached localizations…").font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Reload") { model.reloadImage(of: job) }
                        Button("Export…") { exportImage() }
                            .disabled(image.image == nil)
                            .help("Save the rendered image as PNG or TIFF")
                        Button("Open in Preview") { NSWorkspace.shared.open(URL(fileURLWithPath: image.path)) }
                            .disabled(image.image == nil)
                    }
                }
            }

            if let mip = model.mipImages[job.name], let nsImage = mip.image {
                Section("Maximum intensity projection") {
                    ZoomableImageView(image: nsImage)
                    HStack {
                        Text(mip.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Open in Preview") { NSWorkspace.shared.open(URL(fileURLWithPath: mip.path)) }
                    }
                }
            }

            Section {
                NotesEditor(job: job)
            } header: {
                Text("Notes")
            } footer: {
                if let path = model.notesPath(of: job) {
                    Text("Kept in \((path as NSString).lastPathComponent) next to the results.")
                } else {
                    Text("Notes are kept next to the results once the job has an output name.")
                }
            }

            ForEach(job.children.filter { $0.isGroup && model.hasContent($0) && !isCoveredByHeader($0) }) { group in
                Section {
                    GroupBody(node: group)
                } header: {
                    if let title = group.headerTitle { Text(title) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(model.title(of: job))
        .toolbar {
            if !inOwnWindow {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        JobWindows.shared.open(job, model: model)
                    } label: {
                        Label("Open in New Window", systemImage: "macwindow.on.rectangle")
                    }
                    .help("Show this job in its own window, to compare it with another side by side")
                }
            }
        }
    }

    private func exportImage() {
        guard let source = model.jobImages[job.name]?.path else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .tiff]
        panel.canSelectHiddenExtension = true
        panel.nameFieldStringValue = ((source as NSString).lastPathComponent as NSString).deletingPathExtension + "-export.png"
        panel.directoryURL = URL(fileURLWithPath: source).deletingLastPathComponent()
        panel.message = "Choose a name ending in .png (the engine's own file) or .tif."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.exportImage(of: job, to: url)
        } catch {
            model.alerts.append(SimparmMessage(title: "Could not export the image", message: error.localizedDescription, severity: "Error"))
        }
    }
}

/// Free text about a job, written to disk a moment after typing stops.
struct NotesEditor: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode
    @State private var draft = ""
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        TextEditor(text: $draft)
            .font(.body)
            .frame(minHeight: 60, maxHeight: 160)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Sample, conditions, what to look for…")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { draft = model.notes[job.name] ?? "" }
            .onChange(of: model.notes[job.name] ?? "") { _, now in if now != draft, saveTask == nil { draft = now } }
            .onChange(of: draft) { _, now in
                guard now != (model.notes[job.name] ?? "") else { return }
                saveTask?.cancel()
                saveTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    model.setNotes(now, of: job)
                    saveTask = nil
                }
            }
    }
}

extension JobPage {
    /// Groups whose only content is the progress bar or the count already shown above.
    func isCoveredByHeader(_ group: SimparmNode) -> Bool {
        let entries = group.descendants(ofType: "ProgressEntry") + group.descendants(ofType: "IntegerEntry")
        let all = group.firstDescendant { $0.isEntry && $0.type != "ProgressEntry" && $0.name != "LocalizationCount" } == nil
        return all && !entries.isEmpty
    }
}

struct Stat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2).fontWeight(.semibold).monospacedDigit()
        }
    }
}
