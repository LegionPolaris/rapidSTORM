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
                Button("Load Settings…") { loadSettings() }
                    .keyboardShortcut("o")
                Button("Save Settings…") { saveSettings() }
                    .keyboardShortcut("s")
            }
            CommandMenu("Job") {
                Button("Run") { model.run() }
                    .keyboardShortcut("r")
                Divider()
                Button("Compare Jobs Side by Side") { compareJobs() }
                    .disabled(model.jobs.isEmpty)
                Divider()
                Button(model.focusedJob.map { model.isFinished($0) } == false ? "Stop and Close Job" : "Close Job") {
                    if let job = model.focusedJob { model.close(job) }
                }
                .keyboardShortcut("c", modifiers: .control)
                .disabled(model.focusedJob == nil)
                Button("Stop All Jobs") { model.terminateJobs() }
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

    /// One window per job, tiled across the screen.
    private func compareJobs() {
        JobWindows.shared.compare(model.jobs, model: model)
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
