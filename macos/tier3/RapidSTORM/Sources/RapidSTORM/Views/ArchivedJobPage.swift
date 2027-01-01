import AppKit
import SwiftUI

/// A job opened from its files, in the same layout as a live job: the
/// result image with the same tools, its notes, and a column with its count
/// and the buttons to run it again or reprocess it.
struct ArchivedJobPage: View {
    @Environment(EngineModel.self) private var model
    let job: EngineModel.ArchivedJob
    @State private var image: NSImage?
    @State private var draft = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var showNotes = true
    @State private var showMIP = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(job.title).font(.headline).lineLimit(1)
                Spacer()
                Text("Opened from disk").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
            HStack(spacing: 0) {
                Form {
                    Section {
                        if let image {
                            ZoomableImageView(image: image,
                                              roi: Binding(get: { model.archivedROIs[job.stem] }, set: { model.setArchivedROI($0, of: job) }),
                                              nmPerPixel: nmPerPixel,
                                              plotTitle: job.title)
                            HStack(spacing: Spacing.controls) {
                                Text(job.image ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Open in Preview") { if let p = job.image { NSWorkspace.shared.open(URL(fileURLWithPath: p)) } }
                                    .controlSize(.small)
                            }
                            .padding(.vertical, Spacing.rowInset)
                        } else {
                            HStack {
                                Spacer()
                                VStack(spacing: 8) {
                                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
                                    Text(job.image == nil ? "No result image next to the settings file" : "Could not read the image").foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .frame(height: 220)
                        }
                    } header: {
                        SectionHeader(title: "Result image")
                    }

                    Section {
                        DisclosureGroup(isExpanded: $showMIP) {
                            ProjectionSection(image: model.archivedMIPs[job.stem], key: job.stem, title: job.title,
                                              roi: .constant(nil), nmPerPixel: nil,
                                              build: { model.buildProjection(ofArchived: job) })
                        } label: {
                            Text("Maximum intensity projection").fontWeight(.medium)
                        }
                    }

                    Section {
                        DisclosureGroup(isExpanded: $showNotes) {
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
                            Text("Kept in \((job.stem as NSString).lastPathComponent)-notes.txt next to the results.")
                                .font(.caption).foregroundStyle(.secondary)
                        } label: {
                            Text("Notes").fontWeight(.medium)
                        }
                    }
                }
                .formStyle(.grouped)
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    Stat(title: "Localizations", value: job.count.map { "\($0)" } ?? (job.table == nil ? "–" : "counting…"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Settings").font(.caption).foregroundStyle(.secondary)
                        Text((job.settings as NSString).lastPathComponent).font(.callout).lineLimit(3).help(job.settings)
                    }
                    if let table = job.table {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Localizations file").font(.caption).foregroundStyle(.secondary)
                            Text((table as NSString).lastPathComponent).font(.callout).lineLimit(3).help(table)
                        }
                    }
                    Divider()
                    VStack(spacing: Spacing.stacked) {
                        Button { model.runAgain(job) } label: { Text("Run Again").frame(maxWidth: .infinity) }
                            .help("Load the saved settings and run the localization again as a new job")
                        Button { model.reprocess(job) } label: { Text("Reprocess Localizations").frame(maxWidth: .infinity) }
                            .disabled(job.table == nil)
                            .help("Feed the saved localizations through the outputs again (new image, filters) without fitting")
                    }
                    Spacer()
                }
                .padding(Spacing.bar)
                .frame(width: 230)
            }
        }
        .navigationTitle(job.title)
        .onAppear {
            model.archivedProjectionPoll()
            image = job.image.flatMap { NSImage(contentsOfFile: $0) }
            draft = model.archivedNotes[job.stem] ?? ""
        }
    }

    private var nmPerPixel: CGSize? { model.nmPerPixel(ofArchived: job) }
}
