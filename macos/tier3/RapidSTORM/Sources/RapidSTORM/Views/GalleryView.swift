import SwiftUI

/// All jobs at a glance: a grid of result thumbnails with the job's name,
/// state and count. Click to open the job's page, double-click for its own
/// window.
struct GalleryView: View {
    @Environment(EngineModel.self) private var model
    var onSelect: (SimparmNode) -> Void

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 16)]

    var body: some View {
        ScrollView {
            if model.jobs.isEmpty {
                ContentUnavailableView("No jobs yet", systemImage: "square.grid.2x2",
                                       description: Text("Jobs you run appear here with their result images."))
                    .frame(maxWidth: .infinity, minHeight: 300)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(model.jobs) { job in
                        GalleryCard(job: job)
                            .onTapGesture(count: 2) { JobWindows.shared.open(job, model: model) }
                            .onTapGesture { onSelect(job) }
                            .contextMenu {
                                Button("Open") { onSelect(job) }
                                Button("Open in New Window") { JobWindows.shared.open(job, model: model) }
                                Button("Rename…") { model.jobToRename = job.name }
                                if model.isFinished(job) { Button("Close Job") { model.close(job) } }
                            }
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("All jobs")
    }
}

struct GalleryCard: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode

    var body: some View {
        let finished = model.isFinished(job)
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.black
                if let image = model.jobImages[job.name]?.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    VStack(spacing: 6) {
                        if finished {
                            Image(systemName: "photo").font(.title).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Text(finished ? "No image" : "Running…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Image(systemName: finished ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(finished ? Color.green : Color.accentColor)
                Text(model.title(of: job)).font(.headline).lineLimit(1)
                Spacer()
                if !(model.notes[job.name] ?? "").isEmpty {
                    Image(systemName: "note.text").foregroundStyle(.secondary)
                }
            }
            HStack {
                if let n = model.localizationCount(of: job) { Text("\(n) localizations") }
                Spacer()
                if let s = model.elapsed(of: job) { Text(EngineModel.format(seconds: s)) }
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}
