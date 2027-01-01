import AppKit
import Foundation
import UniformTypeIdentifiers

/// How the result files are named and which formats are written, the
/// projection as a check box, a projection built from the stack after a
/// run, and re-localisation at a changed resolution.
extension EngineModel {

    // MARK: file names

    /// "_5nmpx" for a 5 nm render pixel, "_5x10nmpx" when the axes differ.
    static func resolutionTag(_ nm: CGSize?) -> String {
        guard let nm else { return "" }
        func text(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
        return nm.width == nm.height ? "_\(text(nm.width))nmpx" : "_\(text(nm.width))x\(text(nm.height))nmpx"
    }

    /// The endings of a job's files beside the render: the localizations
    /// table and the settings; older jobs used ".txt" and "-settings.txt".
    static let tableSuffix = "_loclist.txt"
    static let settingsSuffixes = ["_settings.txt", "-settings.txt"]

    static func isSettingsFile(_ path: String) -> Bool { settingsSuffixes.contains { path.hasSuffix($0) } }

    /// The settings file of a job with this stem, new name first, if one exists.
    static func settingsFile(forStem stem: String) -> String? {
        settingsSuffixes.map { stem + $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The localizations file of a job with this stem, if one exists.
    static func tableFile(forStem stem: String) -> String? {
        [stem + tableSuffix, stem + ".txt"].first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Whether any output of a job with this stem is already on disk.
    static func outputsExist(forStem stem: String) -> Bool {
        let folder = (stem as NSString).deletingLastPathComponent, name = (stem as NSString).lastPathComponent
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return false }
        return files.contains { $0.hasPrefix(name + "_") || $0.hasPrefix(name + "-") || $0.hasPrefix(name + ".") }
    }

    /// "_minloc=1000" when the fit judging method applies a minimum
    /// localization strength (the intensity threshold); "" otherwise.
    static func minlocTag(of tree: SimparmNode) -> String {
        guard let method = tree.descendant(named: "FitJudgingMethod"), let chosen = method.value,
              let text = method.child(chosen)?.child("AmplitudeThreshold")?.value else { return "" }
        let number = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        return number.isEmpty ? "" : "_minloc=" + number
    }

    /// The stem without its "_minloc=N" tag.
    static func stripMinloc(_ stem: String) -> String {
        guard let range = stem.range(of: #"_minloc=[0-9.e+-]+$"#, options: .regularExpression) else { return stem }
        return String(stem[..<range.lowerBound])
    }

    /// The stem a job's files are named after, from any of them: the
    /// extension, "_loc" with the resolution tag, "_MIP", "_loclist" and
    /// "_settings" are dropped; the "_minloc=N" tag stays, as every file of
    /// the job but the projection carries it.
    static func baseStem(ofOutput path: String) -> String {
        var stem = path
        for suffix in settingsSuffixes + [tableSuffix, "-notes.txt", regionSuffix] where stem.hasSuffix(suffix) {
            return String(stem.dropLast(suffix.count))
        }
        stem = (stem as NSString).deletingPathExtension
        for suffix in ["-mip", "_MIP"] where stem.hasSuffix(suffix) { stem = String(stem.dropLast(suffix.count)) }
        if stem.hasSuffix("_loc") {
            stem = String(stem.dropLast(4))
            if let range = stem.range(of: #"_[0-9.]+(x[0-9.]+)?nmpx$"#, options: .regularExpression) { stem = String(stem[..<range.lowerBound]) }
        }
        return stem
    }

    /// The localizations-table output in a tree, if any.
    func tableOutput(of tree: SimparmNode) -> SimparmNode? {
        tree.firstDescendant { $0.name == "Table" && $0.child("ToFile") != nil }
    }

    /// The file names the engine will write, given the options: the render,
    /// the localizations table, the settings and the projection.
    func plannedNames(of config: SimparmNode) -> (render: String, table: String, settings: String, projection: String)? {
        guard let basename = config.descendant(named: "Basename")?.value, !basename.isEmpty else { return nil }
        let stem = EngineModel.stem(of: basename)
        let tagged = stem + EngineModel.minlocTag(of: config)
        return (tagged + EngineModel.resolutionTag(nmPerPixel(of: config)) + "_loc.png",
                tagged + EngineModel.tableSuffix,
                tagged + EngineModel.settingsSuffixes[0],
                stem + "_MIP.tif")
    }

    /// The output files follow the input's name, the minimum localization
    /// strength and, for the render, the pixel size:
    /// `<input>_minloc=1000_10nmpx_loc.png`, `<input>_minloc=1000_loclist.txt`,
    /// `<input>_minloc=1000_settings.txt` and `<input>_MIP.tif`. Called
    /// whenever the basename, the threshold or the render resolution changes,
    /// and before Run. A name the user typed is kept.
    func applyNamingDefaults() {
        guard let config, let names = plannedNames(of: config) else { return }
        func apply(_ node: SimparmNode?, _ name: String, _ what: String) {
            guard let node else { return }
            guard node.value != name else { return }
            if userNamedFiles.contains(node.path.joined(separator: "/")) {
                append(log: "\(what) name kept as typed: \(node.value ?? "")")
            } else {
                setDefault(node, to: name)
            }
        }
        if let image = imageOutput(of: config) {
            apply(image.child("ToFile"), names.render, "render")
        } else {
            append(log: "naming defaults: no image output in the options")
        }
        apply(tableOutput(of: config)?.child("ToFile"), names.table, "localizations")
        apply(config.descendant(named: "SaveConfigFile"), names.settings, "settings")
        apply(projectionOutput?.child("ToFile"), names.projection, "projection")
    }

    /// Back to the automatic name for an output the user had typed.
    func resetName(of node: SimparmNode) {
        userNamedFiles.remove(node.path.joined(separator: "/"))
        applyNamingDefaults()
    }

    /// Entries the files box at the top of Output options stands in for.
    func coveredByFilesBox(_ node: SimparmNode) -> Bool {
        guard job(containing: node) == nil else { return false }
        if node.name == "SaveConfigFile" { return true }
        return node.name == "ToFile" && ["Image", "Table", "MaximumImage"].contains(node.parent?.name ?? "")
    }

    /// A group whose visible entries the files box all stands in for.
    func onlyCoveredEntries(_ node: SimparmNode) -> Bool {
        let shown = node.children.filter { hasContent($0) }
        return !shown.isEmpty && shown.allSatisfy { coveredByFilesBox($0) }
    }

    /// A file name the user typed is kept until the options are reset.
    func noteUserNamed(_ node: SimparmNode) {
        userNamedFiles.insert(node.path.joined(separator: "/"))
    }

    // MARK: formats

    /// Once a job's render is complete, write the TIFF copy if asked for and
    /// drop the PNG if not; a later re-bin writes the PNG again and comes back here.
    func finishOutputs(of job: SimparmNode) {
        guard !outputsFinished.contains(job.name), let image = jobImages[job.name], image.image != nil,
              (image.path as NSString).pathExtension.lowercased() == "png" else { return }
        outputsFinished.insert(job.name)
        let png = image.path
        let tif = (png as NSString).deletingPathExtension + ".tif"
        if saveRenderTIFF {
            do {
                try writeTIFF(from: png, to: URL(fileURLWithPath: tif), nmPerPixel: nmPerPixel(of: job))
                append(log: "wrote \((tif as NSString).lastPathComponent)")
            } catch {
                append(log: "could not write \(tif): \(error.localizedDescription)")
                return
            }
            if !saveRenderPNG {
                try? FileManager.default.removeItem(atPath: png)
                imagePathOverride[job.name] = tif
            }
        }
    }

    /// The projection file as the engine wrote it (TIFF) or as built from the
    /// stack; the PNG copy is added or the TIFF dropped as the check boxes say.
    func finishProjection(of job: SimparmNode, path: String) -> String {
        guard (path as NSString).pathExtension.lowercased() != "png", !projectionsFinished.contains(path) else { return path }
        projectionsFinished.insert(path)
        let png = (path as NSString).deletingPathExtension + ".png"
        if saveProjectionPNG {
            do {
                // The TIFF keeps the raw maxima; the PNG is for looking at, stretched.
                try StackReader.writeStretchedPNG(fromTIFF: path, to: URL(fileURLWithPath: png))
            } catch {
                append(log: "could not write \(png): \(error.localizedDescription)")
                return path
            }
            if !saveProjectionTIFF {
                try? FileManager.default.removeItem(atPath: path)
                return png
            }
        }
        return path
    }

    /// A copy of an image file in another format, 16 bits kept.
    static func convert(_ source: String, to url: URL, type: UTType) throws {
        guard let cgSource = CGImageSourceCreateWithURL(URL(fileURLWithPath: source) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(cgSource, 0, nil),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: projection as a check box

    var projectionEnabled: Bool { projectionOutput != nil }

    func setProjectionEnabled(_ on: Bool) {
        if on {
            addProjectionOutput()
        } else if let mip = projectionOutput, let remove = mip.child("RemoveOutput") {
            trigger(remove)
        }
    }

    /// Build the projection of a finished job from its input stack, without
    /// running the localization again.
    func buildProjection(of job: SimparmNode) {
        guard let input = runInfo[job.name]?.input ?? job.descendant(named: "InputFile")?.value, !input.isEmpty else {
            alerts.append(SimparmMessage(title: "No input stack", message: "This job's input file is not known.", severity: "Error"))
            return
        }
        guard let stem = outputStem(of: job) else { return }
        buildProjection(from: input, stem: stem, key: job.name)
    }

    func buildProjection(ofArchived job: ArchivedJob) {
        guard let text = try? String(contentsOfFile: job.settings, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.contains(" in InputFile in value set ") }),
              let range = line.range(of: " in value set ") else {
            alerts.append(SimparmMessage(title: "No input stack", message: "The settings file names no input file.", severity: "Error"))
            return
        }
        let input = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard FileManager.default.fileExists(atPath: input) else {
            alerts.append(SimparmMessage(title: "Input stack not found", message: input, severity: "Error"))
            return
        }
        buildProjection(from: input, stem: job.stem, key: job.stem)
    }

    private func buildProjection(from input: String, stem: String, key: String) {
        guard projectionProgress[key] == nil else { return }
        let output = stem + "_MIP.tif"
        projectionProgress[key] = 0
        append(log: "building projection of \((input as NSString).lastPathComponent)")
        Task { @MainActor [weak self] in
            do {
                try await StackReader.projection(of: input, to: output) { p in
                    Task { @MainActor in self?.projectionProgress[key] = p }
                }
                self?.projectionProgress[key] = nil
                self?.projectionsFinished.remove(output)
                self?.projectionPoll()
                self?.archivedProjectionPoll()
            } catch {
                self?.projectionProgress[key] = nil
                self?.alerts.append(SimparmMessage(title: "Could not build the projection", message: error.localizedDescription, severity: "Error"))
            }
        }
    }

    /// The projection file beside an archived job's results, if any.
    func projectionPath(ofArchived job: ArchivedJob) -> String? {
        EngineModel.projectionCandidates(forStem: job.stem).first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Where a job's projection may sit: beside the other outputs, named after
    /// the input without the "_minloc" tag (older jobs: with it, or "-mip").
    static func projectionCandidates(forStem stem: String) -> [String] {
        let bare = stripMinloc(stem)
        var out = [bare + "_MIP.tif", bare + "_MIP.png"]
        if bare != stem { out += [stem + "_MIP.tif", stem + "_MIP.png"] }
        out.append(stem + "-mip.tif")
        return out
    }

    func archivedProjectionPoll() {
        for job in archived {
            guard let path = projectionPath(ofArchived: job) else { continue }
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if let current = archivedMIPs[job.stem], current.path == path, modified <= current.updated { continue }
            archivedMIPs[job.stem] = JobImage(image: StackReader.displayImage(ofFile: path), path: path, updated: modified)
        }
    }

    // MARK: re-localisation at a changed resolution

    /// Run the finished job again with the render resolution its options now
    /// hold (both axes), as a new job tagged with the resolution.
    func relocalise(_ job: SimparmNode) {
        guard let selector = imageOutput(of: job)?.child("DimensionSelector") else { return }
        var changes: [(path: [String], value: String)] = []
        for axis in ["X", "Y", "Z"] {
            guard let dimension = selector.child("\(axis)Dimension"), let chosen = dimension.value,
                  let node = dimension.child(chosen)?.child("\(axis)Resolution"), let value = node.value else { continue }
            changes.append((Array(node.path.drop { $0 != "DimensionSelector" }), value))
        }
        guard !changes.isEmpty else { return }
        let nm = nmPerPixel(of: job)
        let tag = "-" + EngineModel.resolutionTag(nm).dropFirst().replacingOccurrences(of: "nmpx", with: "nm")
        pendingRelocalise.remove(job.name)
        rerun(job, tag: { _ in nm == nil ? "-relocalised" : tag }, note: "resolution\(tag)") { [weak self] config in
            guard let self else { return false }
            for change in changes {
                if let target = config.firstDescendant(where: { Array($0.path.suffix(change.path.count)) == change.path }) {
                    self.set(target, to: change.value)
                }
            }
            return true
        }
    }

    // MARK: projection tools

    /// Nanometres per camera pixel of a job, for the projection's size readout.
    func cameraPixelSize(of job: SimparmNode) -> CGSize? {
        guard let text = job.descendant(named: "PixelSizeInNM")?.value else { return nil }
        let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let x = parts.first, x > 0 else { return nil }
        return CGSize(width: x, height: parts.count > 1 && parts[1] > 0 ? parts[1] : x)
    }

    func setProjectionROI(_ rect: CGRect?, of job: SimparmNode) { projectionROIs[job.name] = rect }

    /// Run again on the region drawn on the projection (camera pixels).
    func rerunOnProjectionROI(_ job: SimparmNode) {
        guard let roi = projectionROIs[job.name], let nm = cameraPixelSize(of: job) else { return }
        rerun(job, onRegionNm: CGRect(x: roi.minX * nm.width, y: roi.minY * nm.height, width: roi.width * nm.width, height: roi.height * nm.height))
    }
}
