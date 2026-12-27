import Charts
import SwiftUI

/// Localizations per frame, drawn from the job's localizations file as the
/// engine writes it.
struct LivePlotView: View {
    let stream: LocalizationStream

    var body: some View {
        let bins = stream.bins()
        VStack(alignment: .leading, spacing: 6) {
            if bins.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(stream.path == nil ? "Waiting for the localizations file…" : "Waiting for the first block of localizations…")
                        .foregroundStyle(.secondary)
                }
                .frame(height: 60)
            } else {
                Chart(bins) { bin in
                    BarMark(
                        xStart: .value("Frame", bin.start),
                        xEnd: .value("Frame", bin.end),
                        y: .value("Localizations per frame", bin.perFrame)
                    )
                    .foregroundStyle(Color.accentColor)
                }
                .chartXAxisLabel("Frame")
                .chartYAxisLabel("Localizations per frame")
                .chartXScale(domain: 0...max(1, stream.countsPerFrame.count))
                .frame(height: 200)
                Text("\(stream.total) localizations in \(stream.lastFrame + 1) frames so far, \(average) per frame on average")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var average: String {
        guard stream.lastFrame >= 0 else { return "–" }
        return String(format: "%.1f", Double(stream.total) / Double(stream.lastFrame + 1))
    }
}
