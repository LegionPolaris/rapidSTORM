import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: EngineModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Files the app was asked to open before the model existed.
    var pendingFiles: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        if let model { urls.forEach { model.open($0) } } else { pendingFiles += urls }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        application(sender, open: [URL(fileURLWithPath: filename)]); return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        application(sender, open: filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }
}

@main
struct RapidSTORMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = EngineModel()

    var body: some Scene {
        // A single Window scene: a WindowGroup opened a second main window
        // when the app was launched by opening a file.
        Window("rapidSTORM", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear {
                    delegate.model = model
                    if model.status == .starting {
                        model.start()
                        delegate.pendingFiles.forEach { model.open($0) }
                        delegate.pendingFiles.removeAll()
                    }
                }
                .onOpenURL { url in model.open(url) }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(after: .windowArrangement) {
                Button("Compare Jobs Side by Side") { compareJobs() }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
                    .disabled(model.jobs.isEmpty)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Localization Job") { model.newJob() }
                    .keyboardShortcut("n")
                Divider()
                Button("Load Settings…") { loadSettings() }
                    .keyboardShortcut("o")
                Button("Open Finished Job…") { openJob() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Save Settings…") { saveSettings() }
                    .keyboardShortcut("s")
                Divider()
                Button("Save Options as Defaults") { model.saveAsDefaults() }
                    .disabled(model.config == nil)
                Button("Clear Default Options") { model.clearDefaults() }
                    .disabled(!model.hasUserDefaults)
            }
            CommandGroup(replacing: .help) {
                Button("rapidSTORM on GitHub") { open("https://github.com/LegionPolaris/rapidSTORM") }
                Button("Release Notes") { open("https://github.com/LegionPolaris/rapidSTORM/releases") }
                Divider()
                Button("Report a Problem…") { reportProblem() }
                Button("Copy Engine Log") { copyEngineLog() }
            }
            CommandMenu("Job") {
                // Starting work
                Button("Run") { model.run() }
                    .keyboardShortcut("r")
                Button("Batch Localize…") { AuxWindows.shared.show(id: "batch", title: "Batch Localize") { BatchView().environment(model) } }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                // Options for the next run
                Toggle("Maximum-Intensity Projection Output", isOn: Binding(get: { model.projectionEnabled }, set: { model.setProjectionEnabled($0) }))
                    .disabled(model.config == nil)
                Divider()
                // The job in front
                Button("Reprocess Localizations") { if let job = model.focusedJob { model.reprocess(job) } }
                    .disabled(model.focusedJob.map { !model.isFinished($0) } ?? true)
                Button("Re-localise at New Resolution") { if let job = model.focusedJob { model.relocalise(job) } }
                    .disabled(model.focusedJob.map { !model.isFinished($0) } ?? true)
                Button("Build Projection from the Stack") { if let job = model.focusedJob { model.buildProjection(of: job) } }
                    .disabled(model.focusedJob.map { !model.isFinished($0) || model.mipImages[$0.name] != nil } ?? true)
                Button("Rename Job…") { model.jobToRename = model.focusedJob?.name }
                    .disabled(model.focusedJob == nil)
                Divider()
                // Several jobs
                Button("Overlay Channels…") { AuxWindows.shared.show(id: "overlay", title: "Overlay Channels") { OverlayView().environment(model) } }
                    .disabled(model.jobs.isEmpty && model.archived.isEmpty)
                Button("Compare Two Jobs (Colocalisation)…") { AuxWindows.shared.show(id: "coloc", title: "Colocalisation") { ColocalizationView().environment(model) } }
                    .disabled(model.jobs.isEmpty && model.archived.isEmpty)
                Button("Compare Jobs Side by Side") { compareJobs() }
                    .disabled(model.jobs.isEmpty)
                Divider()
                // Stopping
                Button(model.focusedJob.map { model.isFinished($0) } == false ? "Stop and Close Job" : "Close Job") {
                    if let job = model.focusedJob { model.close(job) }
                }
                .keyboardShortcut("c", modifiers: .control)
                .disabled(model.focusedJob == nil)
                Button("Stop All Jobs") { model.terminateJobs() }
                    .disabled(model.jobs.isEmpty)
            }
            CommandMenu("User Level") {
                ForEach(UserLevel.allCases) { level in
                    Button {
                        model.userLevel = level
                    } label: {
                        if model.userLevel == level {
                            Label(level.label, systemImage: "checkmark")
                        } else {
                            Text(level.label)
                        }
                    }
                }
            }
        }
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    /// A new issue on GitHub with the version and system fields filled in.
    private func reportProblem() {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var modelName = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &modelName, &size, nil, 0)
        let mac = String(cString: modelName)
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var c = URLComponents(string: "https://github.com/LegionPolaris/rapidSTORM/issues/new")!
        c.queryItems = [
            URLQueryItem(name: "template", value: "bug.yml"),
            URLQueryItem(name: "version", value: RapidSTORMApp.versionString),
            URLQueryItem(name: "macos", value: "\(os), \(mac)"),
            URLQueryItem(name: "app", value: "Tier 3 (SwiftUI, from the DMG)"),
        ]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }

    private func copyEngineLog() {
        let text = (["rapidSTORM \(RapidSTORMApp.versionString), \(ProcessInfo.processInfo.operatingSystemVersionString)"] + model.log.suffix(300)).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// One window per job, tiled across the screen.
    private func compareJobs() {
        JobWindows.shared.compare(model.jobs, model: model)
    }

    private func openJob() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose the job's _settings.txt file. Its result image or _loclist.txt file beside it also works (older jobs: -settings.txt, .txt)."
        panel.prompt = "Open Job"
        panel.allowedContentTypes = [.plainText, .png, .tiff, .jpeg]
        if panel.runModal() == .OK {
            for url in panel.urls { model.openArchivedJob(at: url) }
        }
    }

    private func loadSettings() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a rapidSTORM settings file (a job's -settings.txt, or one saved from any rapidSTORM front end)."
        if panel.runModal() == .OK, let url = panel.url {
            model.loadSettings(from: url)
        }
    }

    private func saveSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "rapidstorm-settings.txt"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            model.saveSettings(to: url)
        }
    }
}
