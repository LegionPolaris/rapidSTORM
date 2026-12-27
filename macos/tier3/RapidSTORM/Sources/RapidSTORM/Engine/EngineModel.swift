import AppKit
import Foundation
import Observation

enum EngineStatus: Equatable {
    case starting, ready, exited(Int32), failed(String)
}

enum UserLevel: Int, CaseIterable, Identifiable {
    case beginner = 10, intermediate = 20, expert = 30
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .beginner: return "Beginner"
        case .intermediate: return "Intermediate"
        case .expert: return "Expert"
        }
    }
}

/// Where the engine lives: inside this app's bundle, or wherever
/// RAPIDSTORM_ENGINE_APP points during development.
struct EngineLocation {
    let launcher: URL
    let defaultConfig: URL

    static func locate() -> EngineLocation? {
        let env = ProcessInfo.processInfo.environment
        let app: URL
        if let override = env["RAPIDSTORM_ENGINE_APP"] {
            app = URL(fileURLWithPath: override)
        } else {
            app = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rapidSTORM Engine.app")
        }
        let launcher = app.appendingPathComponent("Contents/MacOS/rapidstorm")
        let config = app.appendingPathComponent("Contents/Resources/rapidstorm/dstorm-config.txt")
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { return nil }
        return EngineLocation(launcher: launcher, defaultConfig: config)
    }
}

/// The front end's single source of truth: the node tree the engine declares,
/// plus engine state, messages and the per-job result images.
@MainActor @Observable final class EngineModel {
    let root = SimparmNode(name: "", type: "Root", parent: nil)
    private(set) var status: EngineStatus = .starting
    var userLevel: UserLevel = .beginner
    var alerts: [SimparmMessage] = []
    private(set) var log: [String] = []
    private(set) var attached = false
    private(set) var jobImages: [String: JobImage] = [:]
    /// Wall-clock start and end of each job, measured here: the engine does not report them.
    private(set) var jobTimes: [String: JobTiming] = [:]
    /// Jobs whose result image the engine is rebuilding after a display setting changed.
    private(set) var rebinning: Set<String> = []
    /// Live per-frame localization counts, one stream per job that writes a localizations file.
    private(set) var streams: [String: LocalizationStream] = [:]
    /// What the options said when Run was pressed, kept per job once it appears.
    struct RunInfo { var table: String?; var settings: String?; var basename: String? }
    private var nextRun: RunInfo?
    private var runInfo: [String: RunInfo] = [:]
    /// The job the user is looking at (sidebar selection or key job window), for menu commands.
    var focusedJobName: String?
    var focusedJob: SimparmNode? { focusedJobName.flatMap { root.child($0) } }
    /// Told when a job is dropped, so its window can close.
    var onJobClosed: ((String) -> Void)?

    private var parser: ProtocolParser!
    private var process: EngineProcess?
    private var imageTimer: Timer?

    struct JobImage {
        var image: NSImage?
        var path: String
        var updated: Date
    }

    struct JobTiming {
        var started: Date
        var finished: Date?
        var rebinRequested: Date?
    }

    init() {
        parser = ProtocolParser(root: root)
        parser.onLog = { [weak self] line in self?.append(log: line) }
        parser.onMessage = { [weak self] m in
            // The text-mode image window reports every stored image as a
            // message; that is a log line here, not a dialog.
            if m.title == "Image window message" || m.severity == "Info" {
                self?.append(log: "\(m.title): \(m.message)")
            } else {
                self?.alerts.append(m)
            }
        }
        parser.onAttached = { [weak self] in
            guard let self else { return }
            self.attached = true
            // The engine starts with a bare job; the GUI's "Default" job is
            // the default settings file replayed into it, as the wx GUI does.
            if let defaults = self.defaultConfig { self.loadSettings(from: defaults, announce: false) }
            for url in self.pendingSettingsFiles { self.open(url) }
            self.pendingSettingsFiles.removeAll()
        }
        parser.onAck = { [weak self] n in self?.finishImport(n) }
        parser.onNodeAdded = { [weak self] node in
            guard let self, node.parent === self.root, node.name.hasPrefix("dStormJob") else { return }
            self.jobTimes[node.name] = JobTiming(started: Date())
            self.runInfo[node.name] = self.nextRun
            self.nextRun = nil
            self.streams[node.name] = LocalizationStream { [weak self] in self?.tableCandidates(for: node) ?? [] }
        }
        parser.onValueChanged = { [weak self] node in
            guard let self, node.type == "ProgressEntry", let job = self.job(containing: node),
                  self.jobTimes[job.name]?.finished == nil, self.isFinished(job) else { return }
            self.jobTimes[job.name]?.finished = Date()
        }
    }

    // MARK: engine lifecycle

    func start() {
        guard let location = EngineLocation.locate() else {
            status = .failed("The rapidSTORM engine was not found inside the app bundle.")
            return
        }
        defaultConfig = location.defaultConfig
        let p = EngineProcess(
            executable: location.launcher,
            arguments: ["--SimparmControl"])
        p.onLine = { [weak self] line in self?.parser.feed(line) }
        p.onExit = { [weak self] code in
            self?.status = .exited(code)
            self?.append(log: "engine exited with status \(code)")
        }
        do {
            try p.start()
            process = p
            status = .ready
            p.send("attach")
            startImageTimer()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func shutdown() {
        imageTimer?.invalidate()
        process?.stop()
        process = nil
    }

    // MARK: commands

    func send(_ command: String) {
        append(log: "> " + command)
        process?.send(command)
    }

    private func address(_ node: SimparmNode) -> String {
        node.path.map { "in \($0)" }.joined(separator: " ")
    }

    func set(_ node: SimparmNode, attribute: String = "value", to value: String?) {
        if let value {
            send("\(address(node)) in \(attribute) set \(value)")
        } else {
            send("\(address(node)) in \(attribute) unset")
        }
        if attribute == "value", let job = job(containing: node), isFinished(job),
           let output = imageOutput(of: job), node.isDescendant(of: output),
           node.name != "SaveImage", node.name != "ToFile" {
            if node.name.hasSuffix("Resolution"), let value {
                rerun(job, changing: node, to: value)
            } else {
                noteRebin(of: job)
            }
        }
    }

    /// A display setting (binning, colour scheme, ...) of a finished job changed.
    /// The engine re-feeds the cached localizations through the image output
    /// on its own and rewrites the result file when done; the image timer
    /// picks the new file up. Here we only remember that it is in progress.
    private func noteRebin(of job: SimparmNode) {
        rebinning.insert(job.name)
        jobTimes[job.name]?.rebinRequested = Date()
    }

    /// A binning change on a finished job starts a new job: the finished
    /// job's own settings (the -settings.txt it wrote, else the current
    /// options) with the changed resolution, writing under a new basename so
    /// the two results can be compared. The finished job is left as it is.
    func rerun(_ job: SimparmNode, changing node: SimparmNode, to value: String) {
        let info = runInfo[job.name] ?? RunInfo()
        let suffix = node.path.drop { $0 != "DimensionSelector" }
        let axis = node.name.hasPrefix("X") ? "x" : node.name.hasPrefix("Y") ? "y" : "z"
        let tag = "-" + axis + value.filter { $0.isNumber || $0 == "." } + "nm"
        let apply: () -> Void = { [weak self] in
            guard let self, let config = self.config else { return }
            if let target = config.firstDescendant(where: { Array($0.path.suffix(suffix.count)) == Array(suffix) }) {
                self.set(target, to: value)
            }
            let oldBase = info.basename ?? config.descendant(named: "Basename")?.value ?? ""
            if !oldBase.isEmpty {
                // The basename is usually the input file's path; the engine drops its
                // extension when it derives output names, so drop it before tagging.
                var stem = oldBase
                if ["tif", "tiff", "sif", "stk", "ome"].contains((stem as NSString).pathExtension.lowercased()) {
                    stem = (stem as NSString).deletingPathExtension
                }
                let newBase = stem + tag
                if let b = config.descendant(named: "Basename") { self.set(b, to: newBase) }
                // Output names that followed the old basename are emptied, so the
                // engine derives them from the new one (a value is taken literally).
                for n in config.descendants(where: { $0.name == "ToFile" || $0.name == "SaveConfigFile" }) {
                    if let v = n.value, v.hasPrefix(stem) { self.set(n, to: "") }
                }
            }
            self.append(log: "re-running \(job.title) with \(node.name) = \(value)")
            self.run()
        }
        if let path = info.settings, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            loadSettings(from: URL(fileURLWithPath: path), announce: false, then: apply)
        } else {
            apply()
        }
    }

    /// Open a file the user handed to the app: a settings file is loaded,
    /// an image stack becomes the input file of the first channel.
    func open(_ url: URL) {
        guard attached else { pendingSettingsFiles.append(url); return }   // handled once the options are here
        let ext = url.pathExtension.lowercased()
        if ["tif", "tiff", "sif", "stk", "ome"].contains(ext) || url.lastPathComponent.lowercased().hasSuffix(".ome.tif") {
            if let input = config?.descendant(named: "InputFile") {
                set(input, to: url.path)
            } else {
                alerts.append(SimparmMessage(title: "No input field yet", message: "The options have not arrived from the engine; try again in a moment.", severity: "Warning"))
            }
        } else {
            loadSettings(from: url)
        }
    }

    /// The job a node belongs to, if it is inside one.
    func job(containing node: SimparmNode) -> SimparmNode? {
        var n: SimparmNode? = node
        while let current = n, let parent = current.parent {
            if parent === root { return current.name.hasPrefix("dStormJob") ? current : nil }
            n = parent
        }
        return nil
    }

    /// Seconds a job has been running, or took in all once finished.
    func elapsed(of job: SimparmNode, now: Date = Date()) -> TimeInterval? {
        guard let t = jobTimes[job.name] else { return nil }
        return (t.finished ?? now).timeIntervalSince(t.started)
    }

    static func format(seconds: TimeInterval) -> String {
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        let whole = Int(seconds.rounded())
        if whole < 3600 { return String(format: "%d min %02d s", whole / 60, whole % 60) }
        return String(format: "%d h %02d min", whole / 3600, (whole % 3600) / 60)
    }

    func trigger(_ node: SimparmNode) {
        set(node, to: "1")
    }

    var config: SimparmNode? { root.child("Car") }

    func run() {
        nextRun = RunInfo(
            table: config?.firstDescendant { $0.name == "Table" }?.child("ToFile")?.value,
            settings: config?.descendant(named: "SaveConfigFile")?.value,
            basename: config?.descendant(named: "Basename")?.value)
        if let runTrigger = config?.child("Run") { trigger(runTrigger) }
    }

    /// The job tree does not repeat the localizations file name, so take it
    /// from the options at Run time, or derive it from the image file name.
    private func tableCandidates(for job: SimparmNode) -> [String] {
        var out: [String] = []
        if let p = runInfo[job.name]?.table, !p.isEmpty { out.append(p) }
        if let image = imageOutput(of: job)?.child("ToFile")?.value, !image.isEmpty {
            out.append((image as NSString).deletingPathExtension + ".txt")
        }
        return out
    }

    func stream(of job: SimparmNode) -> LocalizationStream? { streams[job.name] }

    func newJob() {
        if let defaultConfig { loadSettings(from: defaultConfig, announce: false) }
    }

    func saveSettings(to url: URL) {
        send("serialize \(url.path)")
    }

    private var defaultConfig: URL?
    private var pendingSettingsFiles: [URL] = []
    private var importCounter = 0
    private struct PendingImport { let url: URL; let sent: Int; let logMark: Int; let announce: Bool; let then: (() -> Void)? }
    private var pendingImports: [Int: PendingImport] = [:]

    /// Load a settings file written by any rapidSTORM front end (File ▸ Save
    /// Settings here, "Save job options" in the wx GUI, or the `-settings.txt`
    /// a job writes next to its results). As in the wx GUI, the file is
    /// replayed into a fresh job, so it replaces the current job options.
    func loadSettings(from url: URL, announce: Bool = true, then: (() -> Void)? = nil) {
        guard attached else { pendingSettingsFiles.append(url); return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            alerts.append(SimparmMessage(title: "Could not read settings", message: url.path, severity: "Error"))
            return
        }
        let plan = SettingsImport.plan(fileContents: text, tree: root)
        append(log: "> loading \(plan.commands.count) settings from \(url.lastPathComponent), skipping \(plan.skipped.count)")
        send("reset")
        send("localization")
        let logMark = log.count
        for command in plan.commands { process?.send(command) }
        importCounter += 1
        pendingImports[importCounter] = PendingImport(url: url, sent: plan.commands.count, logMark: logMark, announce: announce, then: then)
        send("cmd \(importCounter) nop")      // the engine answers "ack N" once every line before it is processed
    }

    private func finishImport(_ n: Int) {
        guard let job = pendingImports.removeValue(forKey: n) else { return }
        let refused = log[min(job.logMark, log.count)...].filter { $0.hasPrefix("Could not perform action") }
        append(log: "settings from \(job.url.lastPathComponent): \(job.sent - refused.count) applied, \(refused.count) refused")
        job.then?()
        guard job.announce else { return }
        var text = "Applied \(job.sent - refused.count) settings from \(job.url.lastPathComponent)."
        if !refused.isEmpty {
            text += "\n\n\(refused.count) line(s) were not accepted by the engine, for example:\n" + refused.prefix(3).joined(separator: "\n")
        }
        alerts.append(SimparmMessage(title: "Settings loaded", message: text, severity: "Notice"))
    }

    func terminateJobs() { send("terminate_jobs") }

    // MARK: jobs

    var jobs: [SimparmNode] {
        root.children.filter { $0.name.hasPrefix("dStormJob") }
    }

    func isVisible(_ node: SimparmNode) -> Bool {
        node.viewable && node.userLevel <= userLevel.rawValue
    }

    /// Visible, and with at least one entry to show somewhere inside.
    func hasContent(_ node: SimparmNode) -> Bool {
        node.hasVisibleEntries(at: userLevel.rawValue)
    }

    /// The image-display output of a job: the group that owns a SaveImage trigger.
    func imageOutput(of job: SimparmNode) -> SimparmNode? {
        job.firstDescendant { $0.child("SaveImage") != nil && $0.child("ToFile") != nil }
    }

    func progress(of job: SimparmNode) -> SimparmNode? {
        job.descendants(ofType: "ProgressEntry").first
    }

    func localizationCount(of job: SimparmNode) -> Int? {
        job.descendant(named: "LocalizationCount").flatMap { $0.value }.flatMap(Int.init)
    }

    func isFinished(_ job: SimparmNode) -> Bool {
        guard let p = progress(of: job), let v = p.value, let d = Double(v) else { return false }
        return d >= 1 && p.attr("indeterminate") != "true"
    }

    func stop(_ job: SimparmNode) {
        if let t = job.child("StopComputation") { trigger(t) }
    }

    /// The text protocol has no per-job close (only `terminate_jobs` for all of
    /// them), so a finished job is told to stop and then dropped from this
    /// tree; the engine keeps its finished object until it quits.
    func close(_ job: SimparmNode) {
        stop(job)
        root.children.removeAll { $0 === job }
        jobImages[job.name] = nil
        jobTimes[job.name] = nil
        rebinning.remove(job.name)
        streams[job.name] = nil
        runInfo[job.name] = nil
        if focusedJobName == job.name { focusedJobName = nil }
        onJobClosed?(job.name)
    }

    // MARK: result images

    private func startImageTimer() {
        imageTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshImages() }
        }
    }

    private func refreshImages() {
        for job in jobs {
            streams[job.name]?.poll()
            // A job that was already complete when its tree arrived never reports a progress change.
            if jobTimes[job.name]?.finished == nil, isFinished(job) { jobTimes[job.name]?.finished = Date() }
            guard let output = imageOutput(of: job), let path = output.child("ToFile")?.value, !path.isEmpty else { continue }
            let finished = isFinished(job)
            let current = jobImages[job.name]
            if !finished, let save = output.child("SaveImage") {
                // Ask the engine to write its current picture; it lands at ToFile.
                trigger(save)
            }
            // Reload when the file changed, and once more after the job finished.
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let modified = attrs?[.modificationDate] as? Date ?? .distantPast
            if current == nil || modified > current!.updated || current!.path != path {
                let image = NSImage(contentsOfFile: path)
                if image != nil || current == nil {
                    jobImages[job.name] = JobImage(image: image, path: path, updated: modified)
                }
                if image != nil, let asked = jobTimes[job.name]?.rebinRequested, modified >= asked {
                    rebinning.remove(job.name)
                }
            }
            // Give up waiting for a rebuilt image after a minute.
            if let asked = jobTimes[job.name]?.rebinRequested, Date().timeIntervalSince(asked) > 60 {
                rebinning.remove(job.name)
            }
        }
    }

    func reloadImage(of job: SimparmNode) {
        guard let output = imageOutput(of: job), let path = output.child("ToFile")?.value else { return }
        jobImages[job.name] = JobImage(image: NSImage(contentsOfFile: path), path: path, updated: Date())
    }

    private func append(log line: String) {
        log.append(line)
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }
}
