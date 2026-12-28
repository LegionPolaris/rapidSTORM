import AppKit
import SwiftUI

/// A job opened from its files: the result image with the same tools as a
/// live job, its notes, and buttons to run it again or reprocess it.
struct ArchivedJobPage: View {
    @Environment(EngineModel.self) private var model
    let job: EngineModel.ArchivedJob
    @State private var image: NSImage?
    @State private var draft = ""
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 24) {
                    Stat(title: "Localizations", value: job.count.map { "\($0)" } ?? "–")
                    Stat(title: "State", value: "Opened from disk")
                    Spacer()
                }
                LabeledContent("Settings") {
                    Text(job.settings).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            } header: {
                Label(job.title, systemImage: "folder")
            }

            Section("Result image") {
                if let image {
                    ZoomableImageView(image: image,
                                      roi: Binding(get: { model.archivedROIs[job.stem] }, set: { model.setArchivedROI($0, of: job) }),
                                      nmPerPixel: nmPerPixel,
                                      plotTitle: job.title)
                    HStack {
                        Text(job.image ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Open in Preview") { if let p = job.image { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } }
                    }
                } else {
                    Text(job.image == nil ? "No result image next to the settings file" : "Could not read the image").foregroundStyle(.secondary)
                }
            }

            Section {
                TextEditor(text: $draft)
                    .font(.body)
                    .frame(minHeight: 60, maxHeight: 160)
                    .scrollContentBackground(.hidden)
                    .onChange(of: draft) { _, now in
                        guard now != (model.archivedNotes[job.stem] ?? "") else { return }
                        saveTask?.cancel()
                        saveTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(600))
                            guard !Task.isCancelled else { return }
                            model.setArchivedNotes(now, of: job)
                            saveTask = nil
                        }
                    }
            } header: {
                Text("Notes")
            } footer: {
                Text("Kept in \((job.stem as NSString).lastPathComponent)-notes.txt next to the results.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Run") {
                HStack {
                    Button("Run Again") { model.runAgain(job) }
                        .help("Load the saved settings and run the localization again as a new job")
                    Button("Reprocess Localizations") { model.reprocess(job) }
                        .disabled(job.table == nil)
                        .help("Feed the saved localizations through the outputs again (new image, filters) without fitting")
                    Spacer()
                    Button("Close") { model.closeArchivedJob(job) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(job.title)
        .onAppear {
            image = job.image.flatMap { NSImage(contentsOfFile: $0) }
            draft = model.archivedNotes[job.stem] ?? ""
        }
    }

    private var nmPerPixel: CGSize? { model.nmPerPixel(ofArchived: job) }
}
