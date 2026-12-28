import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case section(String)
    case general
    case gallery
    case job(String)
    case archived(String)
}

struct ContentView: View {
    @Environment(EngineModel.self) private var model
    @State private var selection: SidebarItem?
    @State private var dropTargeted = false
    @State private var renameDraft = ""
    @State private var renameFiles = false

    private var sectionNames: String {
        (model.config?.children.map(\.name) ?? []).joined(separator: ",")
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 320)
        } detail: {
            DetailView(selection: selection, onSelect: { selection = $0 })
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { StatusBadge() }
            ToolbarItem(placement: .primaryAction) {
                Picker("User level", selection: $model.userLevel) {
                    ForEach(UserLevel.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .help("Which options are shown: Beginner shows the essentials, Expert everything.")
            }
        }
        .onChange(of: model.jobToRename) { _, name in
            if let name, let job = model.root.child(name) { renameDraft = model.title(of: job) }
        }
        .alert("Rename Job", isPresented: Binding(
            get: { model.jobToRename != nil },
            set: { shown in if !shown { model.jobToRename = nil } }
        )) {
            TextField("Name", text: $renameDraft)
                .onAppear { if let name = model.jobToRename, let job = model.root.child(name) { renameDraft = model.title(of: job) } }
            Button("Rename") {
                if let name = model.jobToRename, let job = model.root.child(name) { model.rename(job, to: renameDraft, renameFiles: false) }
                model.jobToRename = nil
            }
            if let name = model.jobToRename, let job = model.root.child(name), model.isFinished(job) {
                Button("Rename Job and Files") {
                    model.rename(job, to: renameDraft, renameFiles: true)
                    model.jobToRename = nil
                }
            }
            Button("Cancel", role: .cancel) { model.jobToRename = nil }
        } message: {
            Text("\"Rename Job\" changes the name in the sidebar and window titles. \"Rename Job and Files\" also renames the finished job's output files to the new name (same folder, same endings).")
        }
        .onChange(of: sectionNames, initial: true) { _, _ in
            if case .section(let name) = selection, model.config?.child(name) != nil { return }
            if selection == nil || isSectionSelection, let first = model.config?.children.first(where: { $0.isGroup }) {
                selection = .section(first.name)
            }
        }
        .onChange(of: selection) { _, now in
            if case .job(let name) = now { model.focusedJobName = name } else { model.focusedJobName = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            // Back in the main window: menu commands act on the selected job again.
            guard let window = note.object as? NSWindow, JobWindows.shared.jobName(of: window) == nil else { return }
            if case .job(let name) = selection { model.focusedJobName = name } else { model.focusedJobName = nil }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.open(url) }
                }
            }
            return !providers.isEmpty
        }
        .overlay {
            if dropTargeted {
                ContentUnavailableView("Drop to open", systemImage: "arrow.down.doc",
                                       description: Text("A settings file is loaded as the job options; an image stack becomes the input file."))
                    .background(.regularMaterial)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: model.jobs.map(\.name)) { old, new in
            // A new job gets the focus, as its tab did in the old interface.
            if let added = new.first(where: { !old.contains($0) }) { selection = .job(added) }
        }
        .onChange(of: model.archived.map(\.stem)) { old, new in
            if let added = new.first(where: { !old.contains($0) }) { selection = .archived(added) }
            if case .archived(let stem) = selection, !new.contains(stem) {
                selection = model.config?.children.first(where: { $0.isGroup }).map { .section($0.name) }
            }
            if case .job(let name) = selection, !new.contains(name) {
                selection = model.config?.children.first(where: { $0.isGroup }).map { .section($0.name) }
            }
        }
        .alert(model.alerts.first?.title ?? "", isPresented: Binding(
            get: { !model.alerts.isEmpty },
            set: { shown in if !shown, !model.alerts.isEmpty { model.alerts.removeFirst() } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.alerts.first?.message ?? "")
        }
    }

    private var isSectionSelection: Bool {
        if case .section = selection { return true }
        return false
    }
}

struct StatusBadge: View {
    @Environment(EngineModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(colour).frame(width: 8, height: 8)
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: Capsule())
        .fixedSize()
        .help("State of the rapidSTORM engine process")
    }

    private var text: String {
        switch model.status {
        case .starting: return "Starting engine"
        case .ready: return model.attached ? "Engine ready" : "Loading options"
        case .exited(let code): return "Engine exited (\(code))"
        case .failed(let why): return why
        }
    }

    private var colour: Color {
        switch model.status {
        case .ready: return model.attached ? .green : .yellow
        case .starting: return .yellow
        default: return .red
        }
    }
}

struct SidebarView: View {
    @Environment(EngineModel.self) private var model
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Section("Job options") {
                ForEach(sections) { node in
                    Label(node.title, systemImage: icon(for: node.name))
                        .tag(SidebarItem.section(node.name))
                }
                if hasGeneral {
                    Label("General", systemImage: "gearshape").tag(SidebarItem.general)
                }
            }
            Section("Jobs") {
                if model.jobs.isEmpty {
                    Text("No jobs yet").foregroundStyle(.secondary)
                } else {
                    Label("All jobs", systemImage: "square.grid.2x2").tag(SidebarItem.gallery)
                }
                ForEach(model.jobs) { job in
                    JobSidebarRow(job: job).tag(SidebarItem.job(job.name))
                }
                ForEach(model.archived) { job in
                    HStack {
                        Label(job.title, systemImage: "folder").lineLimit(1)
                        Spacer()
                        if let n = job.count { Text("\(n)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    .tag(SidebarItem.archived(job.stem))
                    .contextMenu {
                        Button("Run Again") { model.runAgain(job) }
                        Button("Reprocess Localizations") { model.reprocess(job) }.disabled(job.table == nil)
                        Button("Close") { model.closeArchivedJob(job) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var sections: [SimparmNode] {
        model.config?.children.filter { $0.isGroup && model.hasContent($0) } ?? []
    }

    private var hasGeneral: Bool {
        model.config?.children.contains { $0.isEntry && $0.name != "Run" && model.isVisible($0) } ?? false
    }

    private func icon(for name: String) -> String {
        switch name {
        case "Input": return "tray.and.arrow.down"
        case "Engine": return "cpu"
        case "Output": return "square.and.arrow.up"
        default: return "folder"
        }
    }
}

struct JobSidebarRow: View {
    @Environment(EngineModel.self) private var model
    let job: SimparmNode

    var body: some View {
        let finished = model.isFinished(job)
        HStack {
            Label(model.title(of: job), systemImage: finished ? "checkmark.circle.fill" : "circle.dotted")
                .foregroundStyle(finished ? Color.green : Color.accentColor)
                .lineLimit(1)
            Spacer()
            if !(model.notes[job.name] ?? "").isEmpty {
                Image(systemName: "note.text").foregroundStyle(.secondary).help("This job has notes")
            }
            if let n = model.localizationCount(of: job) {
                Text("\(n)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Rename…") { model.jobToRename = job.name }
            Button("Open in New Window") { JobWindows.shared.open(job, model: model) }
            if model.isFinished(job) {
                Button("Close Job") { model.close(job) }
            } else {
                Button("Stop Computation") { model.stop(job) }
            }
        }
    }
}

/// A job on its own, for side-by-side comparison of several jobs.
struct JobWindow: View {
    @Environment(EngineModel.self) private var model
    let name: String

    var body: some View {
        Group {
            if let job = model.root.child(name) {
                JobPage(job: job, inOwnWindow: true)
                    .safeAreaInset(edge: .bottom, spacing: 0) { RunBar(selection: .job(name)) }
            } else {
                ContentUnavailableView("Job closed", systemImage: "checkmark.circle")
                    .navigationTitle(name)
            }
        }
        .frame(minWidth: 520, minHeight: 480)
    }
}

/// One AppKit window per job, so several can sit side by side. (A second
/// SwiftUI WindowGroup would take over files opened from the Finder, so the
/// extra windows are made here instead.)
@MainActor final class JobWindows {
    static let shared = JobWindows()
    private var windows: [String: NSWindow] = [:]

    func jobName(of window: NSWindow) -> String? { windows.first { $0.value === window }?.key }

    @discardableResult
    func open(_ job: SimparmNode, model: EngineModel) -> NSWindow {
        if let existing = windows[job.name] {
            existing.makeKeyAndOrderFront(nil)
            return existing
        }
        let host = NSHostingController(rootView: JobWindow(name: job.name).environment(model))
        let window = NSWindow(contentViewController: host)
        window.title = model.title(of: job)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 720, height: 900))
        window.isReleasedWhenClosed = false
        window.center()
        windows[job.name] = window
        let name = job.name
        model.onJobClosed = { [weak self] closed in self?.windows[closed]?.close() }
        model.onJobRenamed = { [weak self] renamed, title in self?.windows[renamed]?.title = title }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windows[name] = nil }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.focusedJobName = name }
        }
        window.makeKeyAndOrderFront(nil)
        return window
    }

    /// A window for every job, tiled across the screen.
    func compare(_ jobs: [SimparmNode], model: EngineModel) {
        let windows = jobs.map { open($0, model: model) }
        guard !windows.isEmpty, let screen = windows[0].screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let width = floor(area.width / CGFloat(windows.count))
        for (i, window) in windows.enumerated() {
            window.setFrame(NSRect(x: area.minX + CGFloat(i) * width, y: area.minY, width: width, height: area.height), display: true)
            window.makeKeyAndOrderFront(nil)
        }
    }
}

struct DetailView: View {
    @Environment(EngineModel.self) private var model
    let selection: SidebarItem?
    var onSelect: ((SidebarItem) -> Void)? = nil

    var body: some View {
        Group {
            switch selection {
            case .section(let name):
                if let node = model.config?.child(name) {
                    ConfigPage(node: node)
                } else {
                    waiting
                }
            case .general:
                if let config = model.config {
                    GeneralPage(config: config)
                } else {
                    waiting
                }
            case .gallery:
                GalleryView { onSelect?(.job($0.name)) }
            case .archived(let stem):
                if let job = model.archived.first(where: { $0.stem == stem }) {
                    ArchivedJobPage(job: job)
                } else {
                    ContentUnavailableView("Job closed", systemImage: "folder")
                }
            case .job(let name):
                if let job = model.root.child(name) {
                    JobPage(job: job)
                } else {
                    ContentUnavailableView("Job closed", systemImage: "checkmark.circle")
                }
            case nil:
                if let first = model.config?.children.first(where: { $0.isGroup }) {
                    ConfigPage(node: first)
                } else {
                    waiting
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { RunBar(selection: selection) }
    }

    @ViewBuilder private var waiting: some View {
        switch model.status {
        case .failed(let why):
            ContentUnavailableView("Engine not available", systemImage: "exclamationmark.triangle", description: Text(why))
        case .exited(let code):
            ContentUnavailableView("Engine exited", systemImage: "xmark.octagon", description: Text("Exit status \(code). Relaunch the app."))
        default:
            VStack(spacing: 12) {
                ProgressView()
                Text("Starting the rapidSTORM engine…").foregroundStyle(.secondary)
            }
        }
    }
}

struct RunBar: View {
    @Environment(EngineModel.self) private var model
    let selection: SidebarItem?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                if case .job(let name) = selection, let job = model.root.child(name) {
                    Text(model.isFinished(job) ? "Finished" : "Running…").foregroundStyle(.secondary)
                    Spacer()
                    if model.isFinished(job) {
                        Button("Close Job") { model.close(job) }
                    } else {
                        Button("Stop Computation", role: .destructive) { model.stop(job) }
                    }
                } else {
                    Text(model.jobs.isEmpty ? "" : "\(model.jobs.count) job(s)").foregroundStyle(.secondary)
                    Spacer()
                    @Bindable var model = model
                    TextField("Job name (optional)", text: $model.nextJobName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .help("Names the job and its output files: <input folder>/<name>.png, .txt, …")
                    Button("Run") { model.run() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("r")
                        .disabled(model.config?.child("Run") == nil)
                        .help("Start a localization job with the current options (⌘R)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }
}


/// Tool windows (batch, overlay) that are not tied to one job.
@MainActor final class AuxWindows {
    static let shared = AuxWindows()
    private var windows: [String: NSWindow] = [:]

    func show<V: View>(id: String, title: String, @ViewBuilder content: () -> V) {
        if let w = windows[id] { w.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: content())
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(host.view.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        windows[id] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windows[id] = nil }
        }
        window.makeKeyAndOrderFront(nil)
    }
}
