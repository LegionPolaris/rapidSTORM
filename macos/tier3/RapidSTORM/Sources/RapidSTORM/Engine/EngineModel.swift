import AppKit
import ImageIO
import UniformTypeIdentifiers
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
    /// The libtiff stack reader beside the engine (frame preview, projection after a run).
    var stackTool: URL { launcher.deletingLastPathComponent().appendingPathComponent("rapidstorm-stack") }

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
    var jobImages: [String: JobImage] = [:]
    /// Maximum-intensity projections, for jobs whose options include that output.
    var mipImages: [String: JobImage] = [:]
    /// Result-image paths after a rename of the files (the engine's tree keeps the old name).
    var imagePathOverride: [String: String] = [:]
    /// Projections of jobs opened from disk, by stem.
    var archivedMIPs: [String: JobImage] = [:]
    /// Projection being built from a stack, by job name or archived stem, 0...1.
    var projectionProgress: [String: Double] = [:]
    /// A rectangle drawn on a projection, in camera pixels.
    var projectionROIs: [String: CGRect] = [:]
    /// Finished jobs whose render resolution was changed and not yet re-localised.
    var pendingRelocalise: Set<String> = []
    /// Output names the user typed; the defaults leave them alone.
    var userNamedFiles: Set<String> = []
    /// Values this app set as naming defaults, by node path, to tell them from the user's.
    var autoNamed: [String: String] = [:]
    /// Jobs whose render has been converted or trimmed to the chosen formats.
    var outputsFinished: Set<String> = []
    /// Projection files already converted or trimmed to the chosen formats.
    var projectionsFinished: Set<String> = []
    /// Which formats the result files are kept in (remembered between launches).
    var saveRenderPNG = UserDefaults.standard.object(forKey: "saveRenderPNG") as? Bool ?? true { didSet { UserDefaults.standard.set(saveRenderPNG, forKey: "saveRenderPNG"); if !saveRenderPNG && !saveRenderTIFF { saveRenderTIFF = true } } }
    var saveRenderTIFF = UserDefaults.standard.object(forKey: "saveRenderTIFF") as? Bool ?? false { didSet { UserDefaults.standard.set(saveRenderTIFF, forKey: "saveRenderTIFF"); if !saveRenderPNG && !saveRenderTIFF { saveRenderPNG = true } } }
    var saveProjectionTIFF = UserDefaults.standard.object(forKey: "saveProjectionTIFF") as? Bool ?? true { didSet { UserDefaults.standard.set(saveProjectionTIFF, forKey: "saveProjectionTIFF"); if !saveProjectionPNG && !saveProjectionTIFF { saveProjectionPNG = true } } }
    var saveProjectionPNG = UserDefaults.standard.object(forKey: "saveProjectionPNG") as? Bool ?? false { didSet { UserDefaults.standard.set(saveProjectionPNG, forKey: "saveProjectionPNG"); if !saveProjectionPNG && !saveProjectionTIFF { saveProjectionTIFF = true } } }
    // MARK: workflow state (see EngineModel+Workflow.swift)
    var batch: BatchState?
    /// A title to give the next job that appears (batch entries, named runs, reprocessing).
    var pendingJobTitle: String?
    /// Settings to load back, as ordinary localization options, once a replay job has started.
    var restoreAfterReplay: URL?
    /// The run bar's job-name field; applied to the basename at Run.
    var nextJobName = ""
    /// Finished jobs opened from their files, without the engine.
    var archived: [ArchivedJob] = []
    var archivedNotes: [String: String] = [:]
    var archivedROIs: [String: CGRect] = [:]
    /// Nanometres per rendered pixel of jobs opened from disk, read from their settings file once.
    var archivedPixelSizes: [String: CGSize] = [:]
    /// Wall-clock start and end of each job, measured here: the engine does not report them.
    private(set) var jobTimes: [String: JobTiming] = [:]
    /// Jobs whose result image the engine is rebuilding after a display setting changed.
    private(set) var rebinning: Set<String> = []
    /// Live per-frame localization counts, one stream per job that writes a localizations file.
    var streams: [String: LocalizationStream] = [:]
    /// What the options said when Run was pressed, kept per job once it appears.
    struct RunInfo { var table: String?; var settings: String?; var basename: String?; var input: String? }
    private var nextRun: RunInfo?
    var runInfo: [String: RunInfo] = [:]
    /// The job the user is looking at (sidebar selection or key job window), for menu commands.
    var focusedJobName: String?
    var focusedJob: SimparmNode? { focusedJobName.flatMap { root.child($0) } }
    /// Told when a job is dropped, so its window can close.
    var onJobClosed: ((String) -> Void)?
    /// Titles the user gave jobs; the engine's own "dStorm Job NN" otherwise.
    private(set) var jobTitles: [String: String] = [:]
    /// Told when a job is renamed (job name, new title), so its window can follow.
    var onJobRenamed: ((String, String) -> Void)?
    /// The job a "Rename…" command asked about; the main window shows the dialog.
    var jobToRename: String?
    /// Notes typed on a job page, kept next to the job's outputs as <basename>-notes.txt.
    private(set) var notes: [String: String] = [:]
    /// Result files seen incomplete (still being written) on the last poll.
    private var incompleteImages: Set<String> = []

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
            if let userDefaults = self.userDefaultsIfPresent() { self.loadSettings(from: userDefaults, announce: false) }
            for url in self.pendingSettingsFiles { self.open(url) }
            self.pendingSettingsFiles.removeAll()
        }
        parser.onAck = { [weak self] n in self?.finishImport(n) }
        parser.onNodeAdded = { [weak self] node in
            guard let self else { return }
            // A file entry that appears after the basename was set (the Table
            // output arrives late in a settings file) still gets its name.
            if node.name == "MaximumImage" || node.name == "ToFile" || node.name == "SaveConfigFile", self.job(containing: node) == nil { self.applyNamingDefaults() }
            guard node.parent === self.root, node.name.hasPrefix("dStormJob") else { return }
            self.jobTimes[node.name] = JobTiming(started: Date())
            self.runInfo[node.name] = self.nextRun
            self.nextRun = nil
            self.streams[node.name] = LocalizationStream { [weak self] in self?.tableCandidates(for: node) ?? [] }
            if let title = self.pendingJobTitle, !title.isEmpty {
                self.jobTitles[node.name] = title
                self.pendingJobTitle = nil
            }
            self.batchNoticed(job: node.name)
            if let restore = self.restoreAfterReplay {
                // The options tree is a replay job's; give the user their localization options back.
                self.restoreAfterReplay = nil
                self.loadSettings(from: restore, announce: false)
            }
        }
        parser.onValueChanged = { [weak self] node in
            guard let self else { return }
            if self.job(containing: node) == nil,
               node.name == "Basename" || node.name.hasSuffix("Resolution") || node.name == "AmplitudeThreshold" || node.name == "FitJudgingMethod" {
                self.applyNamingDefaults()
                return
            }
            guard node.type == "ProgressEntry", let job = self.job(containing: node),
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
            // Keep the local copy current at once: the engine echoes the change
            // later, and code that runs before that (Run, batch, rename) must
            // see the value just set, not the old one.
            if attribute == "value" { node.attributes["value"] = value }
        } else {
            send("\(address(node)) in \(attribute) unset")
        }
        if attribute == "value", node.name == "ToFile" || node.name == "SaveConfigFile", job(containing: node) == nil {
            let key = node.path.joined(separator: "/")
            if let value, !value.isEmpty, autoNamed[key] != value {
                userNamedFiles.insert(key)
                append(log: "output name typed: \(node.name) = \(value)")
            } else {
                userNamedFiles.remove(key)
            }
        }
        if attribute == "value", let job = job(containing: node), isFinished(job),
           let output = imageOutput(of: job), node.isDescendant(of: output),
           node.name != "SaveImage", node.name != "ToFile" {
            // A changed resolution is re-localised when the user asks (the
            // engine re-bins meanwhile); any other display change re-bins only.
            if node.name.hasSuffix("Resolution") { pendingRelocalise.insert(job.name) }
            noteRebin(of: job)
        }
    }

    /// A value set as a naming default: remembered so a later edit by the user can be told apart.
    func setDefault(_ node: SimparmNode, to value: String) {
        autoNamed[node.path.joined(separator: "/")] = value
        set(node, to: value)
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
        let suffix = node.path.drop { $0 != "DimensionSelector" }
        let axis = node.name.hasPrefix("X") ? "x" : node.name.hasPrefix("Y") ? "y" : "z"
        let tag = "-" + axis + value.filter { $0.isNumber || $0 == "." } + "nm"
        rerun(job, tag: { _ in tag }, note: "\(node.name) = \(value)") { [weak self] config in
            guard let self, let target = config.firstDescendant(where: { Array($0.path.suffix(suffix.count)) == Array(suffix) }) else { return false }
            self.set(target, to: value)
            return true
        }
    }

    /// Run a finished job again as a new job: its own settings (the
    /// -settings.txt it wrote, else the current options), changed by `change`,
    /// under the basename with `tag(stem)` appended. `change` returns false to
    /// call it off.
    func rerun(_ job: SimparmNode, tag: @escaping (String) -> String, note: String, change: @escaping (SimparmNode) -> Bool) {
        let info = runInfo[job.name] ?? RunInfo()
        let apply: () -> Void = { [weak self] in
            guard let self, let config = self.config else { return }
            guard change(config) else { return }
            let oldBase = info.basename ?? config.descendant(named: "Basename")?.value ?? ""
            if !oldBase.isEmpty {
                let stem = EngineModel.stem(of: oldBase)
                let newBase = stem + tag(stem)
                if let b = config.descendant(named: "Basename") { self.set(b, to: newBase) }
                // Output names that followed the old basename are emptied, so the
                // engine derives them from the new one (a value is taken literally).
                for n in config.descendants(where: { $0.name == "ToFile" || $0.name == "SaveConfigFile" }) {
                    if let v = n.value, v.hasPrefix(stem) { self.set(n, to: "") }
                }
            }
            self.applyNamingDefaults()
            self.append(log: "re-running \(self.title(of: job)) with \(note)")
            self.run()
        }
        if let path = info.settings, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            loadSettings(from: URL(fileURLWithPath: path), announce: false, then: apply)
        } else {
            apply()
        }
    }

    /// The basename is usually the input file's path; the engine drops its
    /// extension when it derives output names.
    static func stem(of basename: String) -> String {
        if ["tif", "tiff", "sif", "stk", "ome"].contains((basename as NSString).pathExtension.lowercased()) {
            return (basename as NSString).deletingPathExtension
        }
        return basename
    }

    // MARK: titles and notes

    func title(of job: SimparmNode) -> String { jobTitles[job.name] ?? job.title }

    func rename(_ job: SimparmNode, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        jobTitles[job.name] = trimmed.isEmpty ? nil : trimmed
        onJobRenamed?(job.name, self.title(of: job))
    }

    /// Where a job's notes live: beside its outputs, or nowhere until the job has an output name.
    func notesPath(of job: SimparmNode) -> String? { sidecarPath(of: job, suffix: "-notes.txt") }

    /// The region file sits beside the notes; "-region" rather than "-roi" so
    /// the ROI re-run's own outputs (stem-roi.txt, .png) cannot overwrite it.
    static let regionSuffix = "-region.txt"

    /// A file beside the job's outputs, named after its basename.
    private func sidecarPath(of job: SimparmNode, suffix: String) -> String? {
        guard let stem = outputStem(of: job) else { return nil }
        return stem + suffix
    }

    /// The stem the job's files are named after: its own image path first,
    /// since the value recorded at run time can predate the engine's reply
    /// to a basename change.
    func outputStem(of job: SimparmNode) -> String? {
        if let image = imageOutput(of: job)?.child("ToFile")?.value, !image.isEmpty {
            return EngineModel.baseStem(ofOutput: image)
        }
        if let b = runInfo[job.name]?.basename, !b.isEmpty { return EngineModel.stem(of: b) }
        return nil
    }

    // MARK: region of interest

    /// A rectangle on the result image, in image pixels with the origin top left.
    private(set) var rois: [String: CGRect] = [:]
    private var roiLoaded: Set<String> = []

    func setROI(_ rect: CGRect?, of job: SimparmNode) {
        rois[job.name] = rect
        guard let path = sidecarPath(of: job, suffix: EngineModel.regionSuffix) else { return }
        if let rect {
            let text = String(format: "%.0f %.0f %.0f %.0f\n", rect.minX, rect.minY, rect.width, rect.height)
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Read a region drawn in an earlier session, once the job's output name is known.
    private func loadROI(of job: SimparmNode) {
        guard !roiLoaded.contains(job.name), let path = sidecarPath(of: job, suffix: EngineModel.regionSuffix) else { return }
        roiLoaded.insert(job.name)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let v = text.split(separator: " ").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if v.count == 4, v[2] > 0, v[3] > 0 { rois[job.name] = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) }
    }

    /// Nanometres per pixel of the rendered image, from the binning resolution
    /// of the dimensions shown on the X and Y axes.
    func nmPerPixel(of job: SimparmNode) -> CGSize? {
        guard let selector = imageOutput(of: job)?.child("DimensionSelector") else { return nil }
        func resolution(_ axis: String) -> Double? {
            guard let dimension = selector.child("\(axis)Dimension"), let chosen = dimension.value,
                  let text = dimension.child(chosen)?.child("\(axis)Resolution")?.value else { return nil }
            return Double(text.filter { $0.isNumber || $0 == "." })
        }
        guard let x = resolution("X"), let y = resolution("Y"), x > 0, y > 0 else { return nil }
        return CGSize(width: x, height: y)
    }

    /// Run the job again with an expression filter that keeps only the
    /// localizations inside the region, as a new job tagged "-roi" (then
    /// "-roi2", "-roi3", ... so earlier region runs are kept).
    func rerunOnROI(_ job: SimparmNode) {
        guard let roi = rois[job.name], let nm = nmPerPixel(of: job) else { return }
        rerun(job, onRegionNm: CGRect(x: roi.minX * nm.width, y: roi.minY * nm.height, width: roi.width * nm.width, height: roi.height * nm.height))
    }

    func rerun(_ job: SimparmNode, onRegionNm roi: CGRect) {
        let expression = String(format: "posx >= %.0f nm && posx <= %.0f nm && posy >= %.0f nm && posy <= %.0f nm",
                                roi.minX, roi.maxX, roi.minY, roi.maxY)
        let tag: (String) -> String = { stem in
            var n = 1
            while EngineModel.outputsExist(forStem: stem + "-roi" + (n == 1 ? "" : String(n))) { n += 1 }
            return "-roi" + (n == 1 ? "" : String(n))
        }
        rerun(job, tag: tag, note: "ROI \(expression)") { [weak self] config in
            guard let self else { return false }
            guard let target = config.firstDescendant(where: { $0.name == "Expression" && $0.path.contains("CommandLine0") }) else {
                self.alerts.append(SimparmMessage(title: "No expression filter",
                                                  message: "The job's outputs have no Expression filter to hold the region. Add one under Output options (it is part of the default output chain).",
                                                  severity: "Error"))
                return false
            }
            self.set(target, to: expression)
            return true
        }
    }

    func setNotes(_ text: String, of job: SimparmNode) {
        notes[job.name] = text
        guard let path = notesPath(of: job) else { return }
        if text.isEmpty {
            try? FileManager.default.removeItem(atPath: path)
        } else {
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// Read notes written in an earlier session, once the job's output name is known.
    private func loadNotes(of job: SimparmNode) {
        guard notes[job.name] == nil, let path = notesPath(of: job) else { return }
        notes[job.name] = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    // MARK: export

    /// Write the job's result image as PNG (a copy of the engine's file) or TIFF.
    func exportImage(of job: SimparmNode, to url: URL) throws {
        guard let source = jobImages[job.name]?.path else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        // Exporting onto the engine's own file would delete it before the copy.
        guard url.standardizedFileURL.path != URL(fileURLWithPath: source).standardizedFileURL.path else { return }
        if url.pathExtension.lowercased() == "png" {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            try fm.copyItem(atPath: source, toPath: url.path)
        } else {
            try writeTIFF(from: source, to: url, nmPerPixel: nmPerPixel(of: job))
        }
        append(log: "exported \(title(of: job)) image to \(url.path)")
    }

    /// An LZW TIFF with the pixel size in the resolution tags and an ImageJ
    /// description, so Fiji opens it calibrated in nanometres.
    func writeTIFF(from source: String, to url: URL, nmPerPixel: CGSize?) throws {
        guard let cgSource = CGImageSourceCreateWithURL(URL(fileURLWithPath: source) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(cgSource, 0, nil),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var tiff: [CFString: Any] = [kCGImagePropertyTIFFCompression: 5]
        if let nm = nmPerPixel {
            tiff[kCGImagePropertyTIFFXResolution] = 1 / nm.width
            tiff[kCGImagePropertyTIFFYResolution] = 1 / nm.height
            tiff[kCGImagePropertyTIFFResolutionUnit] = 1
            tiff[kCGImagePropertyTIFFImageDescription] = "ImageJ=1.54f\nunit=nm\n"
        }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyTIFFDictionary: tiff] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: user defaults

    /// Options the user saved as the starting point for new jobs.
    static let userDefaultsURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("rapidSTORM/default-settings.txt")
    }()

    /// Observable, so the File menu's items enable and disable with it.
    private(set) var hasUserDefaults = FileManager.default.fileExists(atPath: EngineModel.userDefaultsURL.path)

    /// The file may have been removed by hand since the app started.
    private func userDefaultsIfPresent() -> URL? {
        hasUserDefaults = FileManager.default.fileExists(atPath: EngineModel.userDefaultsURL.path)
        return hasUserDefaults ? EngineModel.userDefaultsURL : nil
    }

    func saveAsDefaults() {
        let url = EngineModel.userDefaultsURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        send("serialize \(url.path)")
        afterAck { [weak self] in
            guard let self else { return }
            // Defaults are about how to process, not which file: drop the input
            // file and output name so a new job does not start on the old data.
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let kept = text.split(separator: "\n", omittingEmptySubsequences: false).filter {
                    !$0.contains(" in InputFile in value set ") && !$0.contains(" in Basename in value set ")
                }
                try? kept.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            self.hasUserDefaults = FileManager.default.fileExists(atPath: url.path)
            self.alerts.append(SimparmMessage(title: "Default options saved",
                                              message: "New jobs start from the current options (without the input file and output name). Use File ▸ Clear Default Options to return to rapidSTORM's own defaults.",
                                              severity: "Notice"))
        }
    }

    func clearDefaults() {
        try? FileManager.default.removeItem(at: EngineModel.userDefaultsURL)
        hasUserDefaults = false
    }

    /// Open a file the user handed to the app: a settings file is loaded,
    /// an image stack becomes the input file of the first channel.
    func open(_ url: URL) {
        guard attached else { pendingSettingsFiles.append(url); return }   // handled once the options are here
        let ext = url.pathExtension.lowercased()
        // A finished job's result image or localizations file (its settings file beside it) opens the job from disk.
        if ["png", "jpg", "jpeg", "tif", "tiff", "txt"].contains(ext), !EngineModel.isSettingsFile(url.path),
           EngineModel.settingsFile(forStem: EngineModel.baseStem(ofOutput: url.path)) != nil {
            openArchivedJob(at: url)
            return
        }
        if ["tif", "tiff", "sif", "stk", "ome"].contains(ext) || url.lastPathComponent.lowercased().hasSuffix(".ome.tif") {
            // With several channels, the stack fills the first channel that has no file yet.
            let inputs = config?.descendants(where: { $0.name == "InputFile" }) ?? []
            if let input = inputs.first(where: { ($0.value ?? "").isEmpty }) ?? inputs.first {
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
        applyNextJobName()
        applyNamingDefaults()
        // Two channels on one file is usually a slip when adding a channel.
        let inputs = (config?.descendants(where: { $0.name == "InputFile" }) ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
        if inputs.count > Set(inputs).count, let file = inputs.first(where: { f in inputs.filter { $0 == f }.count > 1 }) {
            alerts.append(SimparmMessage(title: "Two channels read the same file",
                                         message: "\((file as NSString).lastPathComponent) is the input of more than one channel. Set Input options ▸ Number of input channels to 1 unless this is intended.",
                                         severity: "Warning"))
        }
        if let problem = missingPaths() {
            alerts.append(SimparmMessage(title: "A file or folder does not exist", message: problem, severity: "Error"))
            return
        }
        nextRun = RunInfo(
            table: config?.firstDescendant { $0.name == "Table" }?.child("ToFile")?.value,
            settings: config?.descendant(named: "SaveConfigFile")?.value,
            basename: config?.descendant(named: "Basename")?.value,
            input: config?.descendant(named: "InputFile")?.value)
        if let runTrigger = config?.child("Run") { trigger(runTrigger) }
    }

    /// Input files and output folders that are not on this Mac, as a message,
    /// or nil when every path exists. Settings saved on another computer, a
    /// moved folder or a typo would otherwise fail inside the engine with a
    /// bare "No such file or directory".
    func missingPaths() -> String? {
        guard let config else { return nil }
        let fm = FileManager.default
        var lines: [String] = []
        for input in config.descendants(where: { $0.name == "InputFile" }) {
            if let v = input.value, !v.isEmpty, !fm.fileExists(atPath: v) { lines.append("Input file: \(v)") }
        }
        var folders: [String] = []
        if let base = config.descendant(named: "Basename")?.value, base.contains("/") {
            folders.append((base as NSString).deletingLastPathComponent)
        }
        for n in config.descendants(where: { $0.name == "ToFile" || $0.name == "SaveConfigFile" }) {
            if let v = n.value, v.contains("/") { folders.append((v as NSString).deletingLastPathComponent) }
        }
        for dir in Set(folders).sorted() where !dir.isEmpty && !fm.fileExists(atPath: dir) {
            lines.append("Output folder: \(dir)")
        }
        guard !lines.isEmpty else { return nil }
        let basename = config.descendant(named: "Basename")?.desc ?? "Output file basename"
        return "The job was not started.\n\n" + lines.joined(separator: "\n")
            + "\n\nChoose the input file again (or drop it on the window); the output names follow it. Or set Input options ▸ \(basename) to a folder on this Mac."
    }

    /// The job tree does not repeat the localizations file name, so take it
    /// from the options at Run time, or derive it from the image file name.
    func tableCandidates(for job: SimparmNode) -> [String] {
        var out: [String] = []
        // The job's own image path is authoritative: the value recorded at run
        // time may predate the engine's reply to a basename change.
        if let image = imageOutput(of: job)?.child("ToFile")?.value, !image.isEmpty {
            let stem = EngineModel.baseStem(ofOutput: image)
            out.append(stem + EngineModel.tableSuffix)
            out.append(stem + ".txt")           // jobs written before the _loclist name
        }
        if let p = runInfo[job.name]?.table, !p.isEmpty { out.append(p) }
        return out
    }

    /// The settings file a job wrote, if any of the likely places holds one.
    func settingsPath(of job: SimparmNode) -> String? {
        var out: [String] = []
        if let p = job.descendant(named: "SaveConfigFile")?.value, !p.isEmpty { out.append(p) }
        if let image = imageOutput(of: job)?.child("ToFile")?.value, !image.isEmpty {
            let stem = EngineModel.baseStem(ofOutput: image)
            out += EngineModel.settingsSuffixes.map { stem + $0 }
        }
        if let p = runInfo[job.name]?.settings, !p.isEmpty { out.append(p) }
        return out.first { FileManager.default.fileExists(atPath: $0) }
    }

    func stream(of job: SimparmNode) -> LocalizationStream? { streams[job.name] }

    func newJob() {
        userNamedFiles.removeAll()
        if let defaultConfig { loadSettings(from: defaultConfig, announce: false) }
        if let userDefaults = userDefaultsIfPresent() { loadSettings(from: userDefaults, announce: false) }
    }

    func saveSettings(to url: URL) {
        send("serialize \(url.path)")
    }

    private var defaultConfig: URL?
    private var pendingSettingsFiles: [URL] = []
    private var importCounter = 0
    private struct PendingImport { let url: URL; let sent: Int; let logMark: Int; let announce: Bool; let foreign: [String]; let then: (() -> Void)? }
    private var pendingImports: [Int: PendingImport] = [:]
    private var pendingAcks: [Int: () -> Void] = [:]

    /// Run `then` once the engine has processed everything sent so far.
    func afterAck(_ then: @escaping () -> Void) {
        importCounter += 1
        pendingAcks[importCounter] = then
        send("cmd \(importCounter) nop")
    }

    /// Load a settings file written by any rapidSTORM front end (File ▸ Save
    /// Settings here, "Save job options" in the wx GUI, or the `-settings.txt`
    /// a job writes next to its results). As in the wx GUI, the file is
    /// replayed into a fresh job, so it replaces the current job options.
    /// `mode` is the engine's job kind: "localization" fits a stack, "replay_job" reads a localizations file back through the outputs.
    func loadSettings(from url: URL, announce: Bool = true, mode: String = "localization", then: (() -> Void)? = nil) {
        guard attached else { pendingSettingsFiles.append(url); return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            alerts.append(SimparmMessage(title: "Could not read settings", message: url.path, severity: "Error"))
            return
        }
        let plan = SettingsImport.plan(fileContents: text, tree: root)
        append(log: "> loading \(plan.commands.count) settings from \(url.lastPathComponent), skipping \(plan.skipped.count)")
        send("reset")
        send(mode)
        let logMark = log.count
        for command in plan.commands { process?.send(command) }
        importCounter += 1
        pendingImports[importCounter] = PendingImport(url: url, sent: plan.commands.count, logMark: logMark, announce: announce, foreign: plan.foreign, then: then)
        send("cmd \(importCounter) nop")      // the engine answers "ack N" once every line before it is processed
    }

    private func finishImport(_ n: Int) {
        if let then = pendingAcks.removeValue(forKey: n) { then(); return }
        guard let job = pendingImports.removeValue(forKey: n) else { return }
        let refused = log[min(job.logMark, log.count)...].filter { EngineModel.isRefusal($0) }
        append(log: "settings from \(job.url.lastPathComponent): \(job.sent - refused.count) applied, \(refused.count) refused")
        applyNamingDefaults()          // once the whole tree is there: names from basename, threshold and resolution
        job.then?()
        guard job.announce else { return }
        var text = "Applied \(job.sent - refused.count) settings from \(job.url.lastPathComponent)."
        if !refused.isEmpty {
            text += "\n\n\(refused.count) line(s) were not accepted by the engine, for example:\n" + refused.prefix(3).joined(separator: "\n")
        }
        if !job.foreign.isEmpty {
            text += "\n\n\(job.foreign.count) file path(s) in the settings do not exist on this Mac and were left out, for example:\n"
                + job.foreign.prefix(2).joined(separator: "\n")
                + "\n\nChoose the input file (or drop it on the window); the output names follow it."
        }
        alerts.append(SimparmMessage(title: "Settings loaded", message: text, severity: "Notice"))
    }

    /// A refused line makes the engine report "Unknown node 'X'" and then one
    /// "Unknown node" or "Unrecognized command" per remaining token of that
    /// line; only the first of those counts as the refusal.
    static func isRefusal(_ line: String) -> Bool {
        guard line.hasPrefix("Could not perform action") else { return false }
        if line.hasPrefix("Could not perform action: Unknown node ") { return line.contains("'") }
        return !line.hasPrefix("Could not perform action: Unrecognized command")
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
        // The options tree has no SaveImage trigger yet; there the Image output is known by its name.
        job.firstDescendant { $0.child("SaveImage") != nil && $0.child("ToFile") != nil }
            ?? job.firstDescendant { $0.name == "Image" && $0.child("ToFile") != nil && $0.child("DimensionSelector") != nil }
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
        mipImages[job.name] = nil
        imagePathOverride[job.name] = nil
        jobTimes[job.name] = nil
        rebinning.remove(job.name)
        streams[job.name] = nil
        runInfo[job.name] = nil
        jobTitles[job.name] = nil
        notes[job.name] = nil
        rois[job.name] = nil
        roiLoaded.remove(job.name)
        incompleteImages.remove(job.name)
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
        batchPoll()
        projectionPoll()
        archivedProjectionPoll()
        for job in jobs {
            streams[job.name]?.poll()
            // A job that was already complete when its tree arrived never reports a progress change.
            if jobTimes[job.name]?.finished == nil, isFinished(job) { jobTimes[job.name]?.finished = Date() }
            loadNotes(of: job)
            loadROI(of: job)
            guard let output = imageOutput(of: job), let enginePath = output.child("ToFile")?.value, !enginePath.isEmpty else { continue }
            let path = FileManager.default.fileExists(atPath: enginePath) ? enginePath : (imagePathOverride[job.name] ?? enginePath)
            let finished = isFinished(job)
            let current = jobImages[job.name]
            if !finished, let save = output.child("SaveImage") {
                // Ask the engine to write its current picture; it lands at ToFile.
                trigger(save)
            }
            // Reload when the file changed, and once more after the job finished.
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let modified = attrs?[.modificationDate] as? Date ?? .distantPast
            if current == nil || modified > current!.updated || current!.path != path || incompleteImages.contains(job.name) {
                // The engine rewrites the file in place; a PNG without its end
                // marker is still being written and would show as a flash of
                // half an image. Keep the old picture and look again next tick.
                guard EngineModel.isCompleteImageFile(path) else { incompleteImages.insert(job.name); continue }
                incompleteImages.remove(job.name)
                let image = NSImage(contentsOfFile: path)
                if image != nil || current == nil {
                    jobImages[job.name] = JobImage(image: image, path: path, updated: modified)
                }
                if image != nil, let asked = jobTimes[job.name]?.rebinRequested, modified >= asked {
                    rebinning.remove(job.name)
                }
                if image != nil, finished, path == enginePath { outputsFinished.remove(job.name) }
            }
            if finished, !rebinning.contains(job.name) { finishOutputs(of: job) }
            // Give up waiting for a rebuilt image after a minute.
            if let asked = jobTimes[job.name]?.rebinRequested, Date().timeIntervalSince(asked) > 60 {
                rebinning.remove(job.name)
            }
        }
    }

    /// A PNG is complete once its IEND chunk is on disk; other formats are taken as they are.
    static func isCompleteImageFile(_ path: String) -> Bool {
        guard (path as NSString).pathExtension.lowercased() == "png",
              let handle = FileHandle(forReadingAtPath: path) else { return true }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 8 else { return false }
        try? handle.seek(toOffset: size - 8)
        let tail = (try? handle.read(upToCount: 8)) ?? Data()
        return tail == Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
    }

    func reloadImage(of job: SimparmNode) {
        guard let output = imageOutput(of: job), let path = output.child("ToFile")?.value else { return }
        jobImages[job.name] = JobImage(image: NSImage(contentsOfFile: path), path: path, updated: Date())
    }

    func append(log line: String) {
        log.append(line)
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
        EngineModel.logFile.write(line)
    }

    /// The same log on disk, for a report after the fact:
    /// ~/Library/Logs/rapidSTORM/<bundle id>.log, started afresh at each launch.
    static let logFile = LogFile()

    final class LogFile: @unchecked Sendable {
        private let handle: FileHandle?
        let url: URL
        init() {
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/rapidSTORM")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = folder.appendingPathComponent((Bundle.main.bundleIdentifier ?? "rapidSTORM") + ".log")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
        }
        func write(_ line: String) {
            let stamp = ISO8601DateFormatter().string(from: Date())
            handle?.write(Data((stamp + " " + line + "\n").utf8))
        }
    }
}
