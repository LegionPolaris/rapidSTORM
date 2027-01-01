import AppKit
import Foundation

/// M3 workflow: batch runs, job names that reach the files, jobs opened
/// from their outputs without running, reprocessing a localizations file,
/// and the maximum-intensity projection output.
extension EngineModel {

    // MARK: batch

    struct BatchState {
        var queue: [URL]
        var running: Set<String> = []
        var done: [String] = []
        var total: Int
        var concurrency: Int
        var settings: URL
        var starting: URL?          // the input whose job has been asked for and not yet appeared
        var cancelled = false
    }

    /// Run the current job options over several input files, `concurrency`
    /// jobs at a time. The options are snapshotted first, so the user can
    /// change them while the batch runs.
    func startBatch(files: [URL], concurrency: Int) {
        guard !files.isEmpty, batch == nil else { return }
        let snapshot = FileManager.default.temporaryDirectory
            .appendingPathComponent("rapidstorm-batch-\(ProcessInfo.processInfo.processIdentifier).txt")
        send("serialize \(snapshot.path)")
        afterAck { [weak self] in
            guard let self else { return }
            self.batch = BatchState(queue: files, total: files.count, concurrency: max(1, concurrency), settings: snapshot)
            self.append(log: "batch: \(files.count) file(s), \(concurrency) at a time")
            self.pumpBatch()
        }
    }

    func cancelBatch() {
        guard var b = batch else { return }
        b.queue.removeAll()
        b.cancelled = true
        batch = b
        finishBatchIfDone()
    }

    /// Start the next queued file when there is room. One start at a time:
    /// the job's node has to appear before the next settings replay, or the
    /// two replays would interleave on the one option tree.
    func pumpBatch() {
        guard var b = batch, b.starting == nil, b.running.count < b.concurrency, !b.queue.isEmpty else {
            finishBatchIfDone()
            return
        }
        let url = b.queue.removeFirst()
        b.starting = url
        batch = b
        loadSettings(from: b.settings, announce: false) { [weak self] in
            guard let self, let config = self.config else { return }
            if let input = config.descendant(named: "InputFile") { self.set(input, to: url.path) }
            if let basename = config.descendant(named: "Basename") { self.set(basename, to: EngineModel.stem(of: url.path)) }
            self.pendingJobTitle = (EngineModel.stem(of: url.path) as NSString).lastPathComponent
            self.run()
        }
    }

    /// Called when a job node appears: ties it to the batch entry that asked for it.
    func batchNoticed(job name: String) {
        guard var b = batch, b.starting != nil else { return }
        b.starting = nil
        b.running.insert(name)
        batch = b
        pumpBatch()
    }

    /// Called from the image timer: finished batch jobs free a slot.
    func batchPoll() {
        guard var b = batch else { return }
        let finished = b.running.filter { name in root.child(name).map { isFinished($0) } ?? true }
        guard !finished.isEmpty else { return }
        b.running.subtract(finished)
        b.done.append(contentsOf: finished)
        batch = b
        pumpBatch()
    }

    private func finishBatchIfDone() {
        guard let b = batch, b.queue.isEmpty, b.running.isEmpty, b.starting == nil else { return }
        try? FileManager.default.removeItem(at: b.settings)
        append(log: "batch finished: \(b.done.count) job(s)\(b.cancelled ? ", cancelled" : "")")
        batch = nil
    }

    // MARK: names that reach the files

    /// Characters that cannot go into a file name.
    static func fileSafe(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.newlines).union(.controlCharacters)
        let cleaned = title.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) }
        return String(cleaned).trimmingCharacters(in: .whitespaces)
    }

    /// Before Run: a job name given in the run bar names the job and its
    /// output files (`<input folder>/<name>.*`).
    func applyNextJobName() {
        let name = EngineModel.fileSafe(nextJobName)
        guard !name.isEmpty, let config else { return }
        pendingJobTitle = nextJobName.trimmingCharacters(in: .whitespaces)
        let input = config.descendant(named: "InputFile")?.value ?? ""
        let folder = input.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : (input as NSString).deletingLastPathComponent
        if let basename = config.descendant(named: "Basename") {
            set(basename, to: (folder as NSString).appendingPathComponent(name))
        }
        nextJobName = ""
    }

    /// Rename a finished job and, when asked, every output file that starts
    /// with its basename: `stem.png`, `stem.txt`, `stem-settings.txt`,
    /// `stem-notes.txt`, ... become `newstem.png` and so on.
    func rename(_ job: SimparmNode, to title: String, renameFiles: Bool) {
        rename(job, to: title)
        guard renameFiles, isFinished(job) else { return }
        let safe = EngineModel.fileSafe(title)
        guard !safe.isEmpty, let oldBase = outputStem(of: job), !oldBase.isEmpty else { return }
        let oldStem = EngineModel.stem(of: oldBase)
        let folder = (oldStem as NSString).deletingLastPathComponent
        let newStem = (folder as NSString).appendingPathComponent(safe)
        guard newStem != oldStem else { return }
        let fm = FileManager.default
        let prefix = (oldStem as NSString).lastPathComponent
        // Only the job's own products move: never the input stack, which often
        // shares the stem (stack.tif -> stack.png), nor anything else that merely
        // starts with the same name.
        let inputPath = runInfo[job.name]?.input ?? ""
        let outputPaths = Set(job.descendants(where: { $0.name == "ToFile" || $0.name == "SaveConfigFile" }).compactMap { $0.value }.filter { !$0.isEmpty })
        var moved = 0
        for file in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
            guard file.hasPrefix(prefix) else { continue }
            let rest = String(file.dropFirst(prefix.count))
            let from = (folder as NSString).appendingPathComponent(file)
            guard from != inputPath else { continue }
            let isProduct = outputPaths.contains(from)
                || rest.hasPrefix("-") || rest.hasPrefix("_")
                || [".png", ".jpg", ".jpeg", ".txt"].contains(rest.lowercased())
            guard isProduct else { continue }
            let to = newStem + rest
            if fm.fileExists(atPath: to) { continue }
            if (try? fm.moveItem(atPath: from, toPath: to)) != nil { moved += 1 }
        }
        runInfo[job.name]?.basename = newStem
        if let t = runInfo[job.name]?.table, t.hasPrefix(oldStem) { runInfo[job.name]?.table = newStem + t.dropFirst(oldStem.count) }
        if let image = jobImages[job.name], image.path.hasPrefix(oldStem) {
            imagePathOverride[job.name] = newStem + image.path.dropFirst(oldStem.count)
            jobImages[job.name] = JobImage(image: image.image, path: imagePathOverride[job.name]!, updated: image.updated)
        }
        // The per-frame stream was reading the old table; start it again on the new name.
        streams[job.name] = LocalizationStream { [weak self] in self?.tableCandidates(for: job) ?? [] }
        append(log: "renamed \(moved) file(s) of \(job.name) to \(newStem)")
    }

    // MARK: jobs opened from their outputs

    struct ArchivedJob: Identifiable, Hashable {
        var stem: String
        var settings: String
        var image: String?
        var table: String?
        var count: Int?
        var title: String
        var id: String { stem }
    }

    /// Open a finished job from any of its files: its `_settings.txt`, result
    /// image or `_loclist.txt`. Nothing runs; the page shows what is on disk
    /// and offers to run again or reprocess. The localizations are counted
    /// in the background, so a large table never holds the window.
    func openArchivedJob(at url: URL) {
        let stem = EngineModel.baseStem(ofOutput: url.path)
        let fm = FileManager.default
        guard let settings = EngineModel.settingsFile(forStem: stem) else {
            let wanted = ((stem as NSString).lastPathComponent) + EngineModel.settingsSuffixes[0]
            alerts.append(SimparmMessage(title: "Not a rapidSTORM job",
                                         message: "No \(wanted) next to \(url.lastPathComponent). Choose the job's _settings.txt file, or its result image or _loclist.txt beside it.",
                                         severity: "Error"))
            return
        }
        if archived.contains(where: { $0.stem == stem }) { return }
        let folder = (stem as NSString).deletingLastPathComponent, name = (stem as NSString).lastPathComponent
        let renders = ((try? fm.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasPrefix(name + "_") && $0.contains("_loc.") && ["png", "tif", "tiff"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { (folder as NSString).appendingPathComponent($0) }
        let image = (renders + [stem + ".png", stem + ".tif", stem + ".tiff", stem + ".jpg"]).first { fm.fileExists(atPath: $0) }
        let table = EngineModel.tableFile(forStem: stem)
        let job = ArchivedJob(stem: stem, settings: settings, image: image, table: table, count: nil,
                              title: (stem as NSString).lastPathComponent)
        archived.append(job)
        archivedNotes[stem] = (try? String(contentsOfFile: stem + "-notes.txt", encoding: .utf8)) ?? ""
        if let text = try? String(contentsOfFile: stem + EngineModel.regionSuffix, encoding: .utf8) {
            let v = text.split(separator: " ").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if v.count == 4, v[2] > 0, v[3] > 0 { archivedROIs[stem] = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) }
        }
        archivedPixelSizes[stem] = EngineModel.pixelSize(inSettingsFile: settings)
        append(log: "opened job \(stem)")
        if let table {
            Task { [weak self] in
                let n = await Task.detached(priority: .utility) { EngineModel.countLocalizations(in: table) }.value
                guard let self, let i = self.archived.firstIndex(where: { $0.stem == stem }) else { return }
                self.archived[i].count = n
            }
        }
    }

    /// Lines of a localizations file that are not comments: read as bytes in
    /// pieces, so a table of a few hundred megabytes is counted in well under
    /// a second and the window is never held.
    nonisolated static func countLocalizations(in path: String) -> Int? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var count = 0, atLineStart = true
        while let data = try? handle.read(upToCount: 4 << 20), !data.isEmpty {
            for byte in data {
                if atLineStart {
                    if byte != UInt8(ascii: "#"), byte != UInt8(ascii: "\n"), byte != UInt8(ascii: "\r") { count += 1 }
                    atLineStart = false
                }
                if byte == UInt8(ascii: "\n") { atLineStart = true }
            }
        }
        return count
    }

    /// Nanometres per rendered pixel of an archived job, read from its settings file when it was opened.
    func nmPerPixel(ofArchived job: ArchivedJob) -> CGSize? { archivedPixelSizes[job.stem] }

    /// The binning resolution in a settings file (any line ending, as
    /// settings travel from Windows too).
    static func pixelSize(inSettingsFile path: String) -> CGSize? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var xDim = "PositionX", yDim = "PositionY"
        let lines = text.components(separatedBy: .newlines)
        func last(_ line: String) -> String { String(line.split(separator: " ").last ?? "").trimmingCharacters(in: .whitespaces) }
        for line in lines {
            if line.contains(" in XDimension in value set ") { xDim = last(line) }
            if line.contains(" in YDimension in value set ") { yDim = last(line) }
        }
        var x: Double?, y: Double?
        for line in lines {
            if line.contains(" in XDimension in \(xDim) in XResolution in value set ") { x = Double(last(line).filter { $0.isNumber || $0 == "." }) }
            if line.contains(" in YDimension in \(yDim) in YResolution in value set ") { y = Double(last(line).filter { $0.isNumber || $0 == "." }) }
        }
        guard let x, let y, x > 0, y > 0 else { return nil }
        return CGSize(width: x, height: y)
    }

    func closeArchivedJob(_ job: ArchivedJob) {
        archived.removeAll { $0.stem == job.stem }
        archivedNotes[job.stem] = nil
        archivedROIs[job.stem] = nil
        archivedPixelSizes[job.stem] = nil
    }

    func setArchivedNotes(_ text: String, of job: ArchivedJob) {
        archivedNotes[job.stem] = text
        let path = job.stem + "-notes.txt"
        if text.isEmpty { try? FileManager.default.removeItem(atPath: path) } else { try? text.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    func setArchivedROI(_ rect: CGRect?, of job: ArchivedJob) {
        archivedROIs[job.stem] = rect
        let path = job.stem + EngineModel.regionSuffix
        if let rect {
            try? String(format: "%.0f %.0f %.0f %.0f\n", rect.minX, rect.minY, rect.width, rect.height).write(toFile: path, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Run the job again from its saved settings, as a new live job.
    func runAgain(_ job: ArchivedJob) {
        loadSettings(from: URL(fileURLWithPath: job.settings), announce: false) { [weak self] in
            self?.pendingJobTitle = job.title + " (again)"
            self?.run()
        }
    }

    /// Feed the job's localizations file back through the output chain
    /// (image, filters, ...) without fitting again: the engine reads its own
    /// `.txt` as an input.
    func reprocess(_ job: ArchivedJob) {
        guard let table = job.table else { return }
        loadSettings(from: URL(fileURLWithPath: job.settings), announce: false, mode: "replay_job") { [weak self] in
            guard let self else { return }
            self.pendingJobTitle = job.title + " (reprocessed)"
            self.restoreAfterReplay = URL(fileURLWithPath: job.settings)
            self.setInputToLocalizations(table, basename: job.stem + "-reprocessed")
            self.run()
        }
    }

    /// The same for a live finished job.
    func reprocess(_ job: SimparmNode) {
        guard let table = tableCandidates(for: job).first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            alerts.append(SimparmMessage(title: "No localizations file", message: "This job did not write a localizations file to read back.", severity: "Error"))
            return
        }
        let stem = (table as NSString).deletingPathExtension
        let title = self.title(of: job)
        let apply: () -> Void = { [weak self] in
            guard let self else { return }
            self.pendingJobTitle = title + " (reprocessed)"
            self.setInputToLocalizations(table, basename: stem + "-reprocessed")
            self.run()
        }
        if let path = settingsPath(of: job) {
            restoreAfterReplay = URL(fileURLWithPath: path)
            loadSettings(from: URL(fileURLWithPath: path), announce: false, mode: "replay_job", then: apply)
        } else {
            alerts.append(SimparmMessage(title: "No settings file", message: "This job did not write a settings file next to its results; reprocessing needs one.", severity: "Error"))
        }
    }

    private func setInputToLocalizations(_ table: String, basename: String) {
        guard let config else { return }
        // A replay job has no input images, so the projection output cannot run in it.
        // Nothing may be sent for its nodes afterwards: the engine swallows the
        // line after a refused empty-value set, which would be Run.
        let mip = projectionOutput
        if let mip, let remove = mip.child("RemoveOutput") { trigger(remove) }
        if let method = config.descendant(named: "InputMethod") { set(method, to: "FileMethod") }
        if let input = config.descendant(named: "InputFile") { set(input, to: table) }
        if let type = config.descendant(named: "FileType") { set(type, to: "STM") }
        if let b = config.descendant(named: "Basename") { set(b, to: basename) }
        // Output names that followed the old basename are emptied so the engine derives them again.
        for n in config.descendants(where: { $0.name == "ToFile" || $0.name == "SaveConfigFile" }) {
            if let mip, n.isDescendant(of: mip) { continue }
            if let v = n.value, !v.isEmpty { set(n, to: "") }
        }
    }

    // MARK: maximum-intensity projection

    /// The projection output in the current options, if it has been added.
    var projectionOutput: SimparmNode? {
        config?.firstDescendant { $0.name == "MaximumImage" && ($0.parent?.name.hasPrefix("Output") ?? false) }
    }

    /// Adds the projection output to the current options (Output options ▸ Choose output ▸ Maximum intensity projection).
    func addProjectionOutput() {
        guard projectionOutput == nil, let chooser = config?.child("Output")?.firstDescendant(where: { $0.name == "ChooseTransmission" }) else { return }
        set(chooser, to: "MaximumImage")
    }

    /// The projection file of a job, once written.
    func projectionPath(of job: SimparmNode) -> String? {
        var candidates: [String] = []
        if let out = job.firstDescendant(where: { $0.name == "MaximumImage" }), let path = out.child("ToFile")?.value, !path.isEmpty {
            candidates.append(path)
        }
        // The job's tree may not carry the output's file entry; the file sits next to the other outputs.
        if let base = outputStem(of: job) { candidates += EngineModel.projectionCandidates(forStem: base) }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    func projectionPoll() {
        for job in jobs {
            guard isFinished(job), let path = projectionPath(of: job), FileManager.default.fileExists(atPath: path) else { continue }
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if let current = mipImages[job.name], current.path == path, modified <= current.updated { continue }
            let shown = finishProjection(of: job, path: path)
            let shownDate = (try? FileManager.default.attributesOfItem(atPath: shown))?[.modificationDate] as? Date ?? modified
            mipImages[job.name] = JobImage(image: StackReader.displayImage(ofFile: shown), path: shown, updated: max(modified, shownDate))
        }
    }
}
