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

    /// The stem a job's files are named after, from a render or projection
    /// path: the extension, "_loc", the resolution tag and "_MIP" are dropped.
    static func baseStem(ofOutput path: String) -> String {
        var stem = (path as NSString).deletingPathExtension
        for suffix in ["-mip", "_MIP"] where stem.hasSuffix(suffix) { stem = String(stem.dropLast(suffix.count)) }
        if stem.hasSuffix("_loc") {
            stem = String(stem.dropLast(4))
            if let range = stem.range(of: #"_[0-9.]+(x[0-9.]+)?nmpx$"#, options: .regularExpression) { stem = String(stem[..<range.lowerBound]) }
        }
        return stem
    }

    /// The render and projection files follow the input's name:
    /// `<input>_<res>nmpx_loc.png` and `<input>_MIP.tif`. Called whenever the
    /// basename or the render resolution changes, and before Run.
    func applyNamingDefaults() {
        guard let config, let basename = config.descendant(named: "Basename")?.value, !basename.isEmpty else { return }
        let stem = EngineModel.stem(of: basename)
        if let image = imageOutput(of: config), let toFile = image.child("ToFile") {
            let name = stem + EngineModel.resolutionTag(nmPerPixel(of: config)) + "_loc.png"
            if toFile.value != name {
                if userNamedFiles.contains(toFile.path.joined(separator: "/")) {
                    append(log: "render name kept as typed: \(toFile.value ?? "")")
                } else {
                    setDefault(toFile, to: name)
                }
            }
        } else {
            append(log: "naming defaults: no image output in the options")
        }
        if let mip = projectionOutput, let toFile = mip.child("ToFile") {
            let name = stem + "_MIP.tif"
            if toFile.value != name { setDefault(toFile, to: name) }
        }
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
                try EngineModel.convert(path, to: URL(fileURLWithPath: png), type: .png)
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
        [job.stem + "_MIP.tif", job.stem + "_MIP.png", job.stem + "-mip.tif"].first { FileManager.default.fileExists(atPath: $0) }
    }

    func archivedProjectionPoll() {
        for job in archived {
            guard let path = projectionPath(ofArchived: job) else { continue }
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if let current = archivedMIPs[job.stem], current.path == path, modified <= current.updated { continue }
            archivedMIPs[job.stem] = JobImage(image: NSImage(contentsOfFile: path), path: path, updated: modified)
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
