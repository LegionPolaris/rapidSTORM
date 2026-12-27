import AppKit
import SwiftUI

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
                Text(job.title)
            }

            if let stream = model.stream(of: job) {
                Section("Localizations per frame") {
                    LivePlotView(stream: stream)
                }
            }

            if let image = model.jobImages[job.name] {
                Section("Result image") {
                    if let nsImage = image.image {
                        ZoomableImageView(image: nsImage)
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
                        Button("Open in Preview") { NSWorkspace.shared.open(URL(fileURLWithPath: image.path)) }
                            .disabled(image.image == nil)
                    }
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
        .navigationTitle(job.title)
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
}

extension JobPage {
    /// Groups whose only content is the progress bar or the count already shown above.
    func isCoveredByHeader(_ group: SimparmNode) -> Bool {
        let entries = group.descendants(ofType: "ProgressEntry") + group.descendants(ofType: "IntegerEntry")
        let all = group.firstDescendant { $0.isEntry && $0.type != "ProgressEntry" && $0.name != "LocalizationCount" } == nil
        return all && !entries.isEmpty
    }
}

private struct Stat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2).fontWeight(.semibold).monospacedDigit()
        }
    }
}
