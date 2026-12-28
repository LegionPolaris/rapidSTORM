import AppKit
import SwiftUI

/// A running or finished job, laid out like the classic window: name,
/// progress and state in one line, the result image first with its tools,
/// counts and actions in a column on the right, and the plot, projection,
/// notes and the output settings the engine still lets the user change
/// under disclosure rows.
struct JobPage: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode
    var inOwnWindow = false
    @State private var showPlot = false
    @State private var showMIP = false
    @State private var showNotes = true

    var body: some View {
        let finished = model.isFinished(job)
        let _ = showMIP || model.mipImages[job.name] != nil
        VStack(spacing: 0) {
            JobHeader(job: job)
            Divider()
            HStack(spacing: 0) {
                Form {
                    Section {
                        if let image = model.jobImages[job.name] {
                            if let nsImage = image.image {
                                ZoomableImageView(image: nsImage,
                                                  roi: Binding(get: { model.rois[job.name] }, set: { model.setROI($0, of: job) }),
                                                  nmPerPixel: model.nmPerPixel(of: job),
                                                  onRerunROI: finished ? { model.rerunOnROI(job) } : nil,
                                                  plotTitle: model.title(of: job))
                            } else {
                                placeholder("No image written yet")
                            }
                            if model.pendingRelocalise.contains(job.name) {
                                HStack(spacing: Spacing.controls) {
                                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
                                    Text("The render resolution changed. The picture above is re-binned; run the localization again for the new pixel size.")
                                        .font(.caption)
                                    Spacer()
                                    Button("Re-localise\(EngineModel.resolutionTag(model.nmPerPixel(of: job)).replacingOccurrences(of: "_", with: " at ").replacingOccurrences(of: "nmpx", with: " nm/px"))") { model.relocalise(job) }
                                        .controlSize(.small)
                                        .help("Run this job again as a new job at the resolution now set")
                                    Button("Keep") { model.pendingRelocalise.remove(job.name) }
                                        .controlSize(.small)
                                }
                                .padding(.vertical, Spacing.rowInset)
                            }
                            HStack(spacing: Spacing.controls) {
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
                            .controlSize(.small)
                            .padding(.vertical, Spacing.rowInset)
                        } else {
                            placeholder(finished ? "This job has no image output" : "Waiting for the first image…")
                        }
                    } header: {
                        SectionHeader(title: "Result image")
                    }

                    if let stream = model.stream(of: job) {
                        Section {
                            DisclosureGroup(isExpanded: $showPlot) {
                                LivePlotView(stream: stream)
                            } label: {
                                Text("Localizations per frame").fontWeight(.medium)
                            }
                        }
                    }

                    if finished {
                        Section {
                            DisclosureGroup(isExpanded: $showMIP) {
                                ProjectionSection(image: model.mipImages[job.name], key: job.name, title: model.title(of: job),
                                                  roi: Binding(get: { model.projectionROIs[job.name] }, set: { model.setProjectionROI($0, of: job) }),
                                                  nmPerPixel: model.cameraPixelSize(of: job),
                                                  onRerunROI: { model.rerunOnProjectionROI(job) },
                                                  build: { model.buildProjection(of: job) })
                            } label: {
                                Text("Maximum intensity projection").fontWeight(.medium)
                            }
                        }
                    }

                    Section {
                        DisclosureGroup(isExpanded: $showNotes) {
                            NotesEditor(job: job)
                            Group {
                                if let path = model.notesPath(of: job) {
                                    Text("Kept in \((path as NSString).lastPathComponent) next to the results.")
                                } else {
                                    Text("Notes are kept next to the results once the job has an output name.")
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        } label: {
                            Text("Notes").fontWeight(.medium)
                        }
                    }

                    ForEach(job.children.filter { $0.isGroup && model.hasContent($0) && !isCoveredByHeader($0) }) { group in
                        Section {
                            GroupBody(node: group)
                        } header: {
                            if let title = group.headerTitle { SectionHeader(title: title) }
                        }
                    }
                }
                .formStyle(.grouped)
                Divider()
                JobAside(job: job, inOwnWindow: inOwnWindow, onExport: exportImage)
                    .frame(width: 230)
            }
        }
        .navigationTitle(model.title(of: job))
    }

    private func placeholder(_ text: String) -> some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                if model.isFinished(job) {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
                } else {
                    ProgressView()
                }
                Text(text).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(height: 220)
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

/// Name, rename, progress bar and "Finished · 100 % · 10.2 s" in one line.
struct JobHeader: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode

    var body: some View {
        let finished = model.isFinished(job)
        let progress = model.progress(of: job)
        let fraction = progress?.value.flatMap(Double.init).map { min(max($0, 0), 1) }
        HStack(spacing: Spacing.controls) {
            Text(model.title(of: job)).font(.headline).lineLimit(1)
            Button { model.jobToRename = job.name } label: { Image(systemName: "pencil") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Rename this job")
            if let progress, progress.attr("indeterminate") == "true", !finished {
                ProgressView().progressViewStyle(.linear).frame(maxWidth: .infinity)
            } else {
                ProgressView(value: finished ? 1 : (fraction ?? 0)).progressViewStyle(.linear).frame(maxWidth: .infinity)
                    .tint(finished ? .green : .accentColor)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let percent = finished ? 100 : Int(((fraction ?? 0) * 100).rounded())
                let time = model.elapsed(of: job, now: context.date).map(EngineModel.format(seconds:)) ?? "–"
                Text("\(finished ? "Finished" : "Running") · \(percent) % · \(time)")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, Spacing.bar)
        .padding(.vertical, 10)
    }
}

/// The column beside the image: counts and the job's actions.
struct JobAside: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode
    var inOwnWindow = false
    var onExport: () -> Void

    var body: some View {
        let finished = model.isFinished(job)
        let info = model.runInfo[job.name]
        VStack(alignment: .leading, spacing: 16) {
            Stat(title: "Localizations", value: model.localizationCount(of: job).map { "\($0)" } ?? "–")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Stat(title: "Time taken",
                     value: model.elapsed(of: job, now: context.date).map(EngineModel.format(seconds:)) ?? "–")
            }
            if let n = job.child("ErrorCount")?.value { Stat(title: "Errors", value: n) }
            if let input = info?.input, !input.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Input").font(.caption).foregroundStyle(.secondary)
                    Text((input as NSString).lastPathComponent).font(.callout).lineLimit(3).help(input)
                }
            }
            if let stem = info?.basename ?? model.outputStem(of: job) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Output").font(.caption).foregroundStyle(.secondary)
                    Text((stem as NSString).lastPathComponent).font(.callout).lineLimit(3).help(stem)
                }
            }
            Divider()
            VStack(spacing: Spacing.stacked) {
                if !inOwnWindow {
                    Button { JobWindows.shared.open(job, model: model) } label: { wide("Open in New Window") }
                        .help("Show this job in its own window, to compare it with another side by side")
                }
                Button { model.jobToRename = job.name } label: { wide("Rename…") }
                Button { model.reprocess(job) } label: { wide("Reprocess Localizations") }
                    .disabled(!finished)
                    .help("Feed this job's localizations file through the outputs again without fitting")
                Button(action: onExport) { wide("Export Image…") }
                    .disabled(model.jobImages[job.name]?.image == nil)
                    .help("Save the rendered image as PNG or TIFF")
            }
            Spacer()
            Text("Display options under the image re-bin the cached localizations.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.bar)
    }

    private func wide(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity)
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
