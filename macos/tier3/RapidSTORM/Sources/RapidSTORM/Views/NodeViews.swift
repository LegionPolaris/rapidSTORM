import AppKit
import SwiftUI

/// One page of job options: a grouped form with a section per option group.
struct ConfigPage: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        Form {
            GroupSections(node: node)
        }
        .formStyle(.grouped)
        .navigationTitle(node.title)
    }
}

/// The entries that sit directly on the job (CPU count, auto-terminate, ...).
struct GeneralPage: View {
    @Environment(EngineModel.self) private var model
    let config: SimparmNode

    var body: some View {
        Form {
            Section("General") {
                ForEach(config.children.filter { $0.isEntry && $0.name != "Run" && model.isVisible($0) }) { entry in
                    EntryRow(node: entry)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}

/// A node's own entries as one section, then a section per child group.
struct GroupSections: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        let entries = node.children.filter { $0.isEntry && model.isVisible($0) }
        let groups = node.children.filter { $0.isGroup && model.hasContent($0) }
        if !entries.isEmpty {
            Section(node.title) {
                ForEach(entries) { EntryRow(node: $0) }
            }
        }
        if node.showTabbed {
            Section(node.title) { TabbedGroup(node: node) }
        } else {
            ForEach(groups) { group in
                Section {
                    GroupBody(node: group)
                } header: {
                    if let title = group.headerTitle { Text(title) }
                }
            }
        }
    }
}

/// The rows of a group: entries, and nested groups as disclosure groups.
struct GroupBody: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        if node.showTabbed {
            TabbedGroup(node: node)
        } else {
            ForEach(node.children.filter { model.hasContent($0) }) { child in
                if child.isEntry {
                    EntryRow(node: child)
                } else if child.isGroup {
                    NestedGroup(node: child)
                }
            }
        }
    }
}

struct NestedGroup: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode
    @State private var expanded = true

    var body: some View {
        if !model.hasContent(node) {
            EmptyView()
        } else if let sole = node.soleEntry(at: model.userLevel.rawValue) {
            EntryRow(node: sole)
        } else if node.desc.isEmpty {
            // An unnamed container: show its contents in place.
            GroupBody(node: node)
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                GroupBody(node: node)
            } label: {
                Text(node.title).fontWeight(.medium)
            }
        }
    }
}

/// A `Set` with `showTabbed`: a segmented control over its children.
struct TabbedGroup: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode
    @State private var selected: String = ""

    var body: some View {
        let tabs = node.children.filter { model.hasContent($0) }
        let current = tabs.first { $0.name == selected } ?? tabs.first
        if tabs.count > 1 {
            Picker("", selection: $selected) {
                ForEach(tabs) { Text($0.title).tag($0.name) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onAppear { if current != nil { selected = current!.name } }
        }
        if let current {
            GroupBody(node: current)
        }
    }
}

/// A small "i" that opens the engine's description of an option.
struct HelpButton: View {
    let node: SimparmNode
    @State private var shown = false

    var body: some View {
        if node.help.isEmpty {
            EmptyView()
        } else {
            Button { shown.toggle() } label: {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(node.help)
            .popover(isPresented: $shown, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(node.desc).font(.headline)
                    Text(node.help).fixedSize(horizontal: false, vertical: true)
                    let options = node.children.filter { !$0.help.isEmpty }
                    if !options.isEmpty {
                        Divider()
                        ForEach(options) { option in
                            Text(option.title).fontWeight(.medium)
                            Text(option.help).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
                .frame(width: 340)
            }
        }
    }
}

/// One entry, rendered by its simparm type.
struct EntryRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        Group {
            switch node.type {
            case "BoolEntry": BoolRow(node: node)
            case "ChoiceEntry": ChoiceRow(node: node)
            case "TriggerEntry": TriggerRow(node: node)
            case "ProgressEntry": ProgressRow(node: node)
            case "FileEntry": FileRow(node: node)
            default: TextRow(node: node)
            }
        }
        .disabled(!node.editable)
        .help(node.help)
    }
}

struct BoolRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        HStack {
            Toggle(node.desc, isOn: Binding(
                get: { node.value == "true" },
                set: { model.set(node, to: $0 ? "true" : "false") }
            ))
            .toggleStyle(.switch)
            HelpButton(node: node)
        }
    }
}

struct TriggerRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        LabeledContent("") {
            HStack {
                Button(node.desc) { model.trigger(node) }
                HelpButton(node: node)
            }
        }
    }
}

struct ProgressRow: View {
    let node: SimparmNode

    var body: some View {
        let fraction = node.value.flatMap(Double.init) ?? 0
        if node.attr("indeterminate") == "true" {
            LabeledContent(node.desc) { ProgressView().controlSize(.small) }
        } else {
            ProgressView(value: min(max(fraction, 0), 1)) {
                Text(node.desc)
            } currentValueLabel: {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
            }
        }
    }
}

/// A choice: a pop-up over the child groups; the chosen group's options follow.
struct ChoiceRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode

    var body: some View {
        let options = node.children.filter { model.isVisible($0) }
        let value = node.value ?? ""
        HStack {
            Picker(node.desc, selection: Binding(
                get: { value },
                set: { model.set(node, to: $0) }
            )) {
                if value.isEmpty || !options.contains(where: { $0.name == value }) {
                    Text("None").tag(value)
                }
                ForEach(options) { option in
                    if node.name == "ColourScheme", let swatch = LUTSwatch.image(for: option.name) {
                        Label { Text(option.title) } icon: { Image(nsImage: swatch) }.tag(option.name)
                    } else {
                        Text(option.title).tag(option.name)
                    }
                }
            }
            if node.name == "ColourScheme", let swatch = LUTSwatch.image(for: value, size: NSSize(width: 60, height: 14)) {
                Image(nsImage: swatch).help("The colour palette of the result image")
            }
            HelpButton(node: node)
        }
        if let chosen = node.child(value), chosen.children.contains(where: { model.isVisible($0) }) {
            GroupBody(node: chosen)
                .padding(.leading, 16)
        }
    }
}

/// Integer, float and string entries: one text field per matrix cell,
/// committed on Return or when the field loses focus.
struct TextRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode
    @State private var drafts: [String] = []
    @FocusState private var focused: Int?

    private var cells: Int { max(1, node.rows * node.columns) }

    var body: some View {
        LabeledContent(node.desc) {
            HStack(spacing: 6) {
                if node.isOptional {
                    Toggle("", isOn: Binding(
                        get: { node.value != nil },
                        set: { on in model.set(node, to: on ? (drafts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "0") : nil) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .help("Whether this optional value is given")
                }
                ForEach(0..<cells, id: \.self) { i in
                    TextField("", text: Binding(
                        get: { i < drafts.count ? drafts[i] : "" },
                        set: { if i < drafts.count { drafts[i] = $0 } }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .frame(minWidth: 70, maxWidth: cells > 1 ? 110 : 200)
                    .focused($focused, equals: i)
                    .onSubmit { commit() }
                    .disabled(node.isOptional && node.value == nil)
                }
                if !node.unit.isEmpty {
                    Text(node.unit).foregroundStyle(.secondary).frame(minWidth: 36, alignment: .leading)
                }
                HelpButton(node: node)
            }
        }
        .onAppear { sync() }
        .onChange(of: node.value) { _, _ in sync() }
        .onChange(of: focused) { _, now in if now == nil { commit() } }
    }

    private func sync() {
        let parts = (node.value ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        drafts = (0..<cells).map { $0 < parts.count ? parts[$0] : "" }
    }

    private func commit() {
        let joined = drafts.joined(separator: ",")
        if joined != (node.value ?? ""), !(node.isOptional && node.value == nil) {
            model.set(node, to: joined)
        }
    }
}

/// A file name with a Choose… button. Outputs get a save panel, inputs an open panel.
struct FileRow: View {
    @Environment(EngineModel.self) private var model
    let node: SimparmNode
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var isOutput: Bool {
        node.name.contains("ToFile") || node.name.contains("SaveConfig") || node.name.contains("Basename")
    }

    var body: some View {
        LabeledContent(node.desc) {
            HStack {
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 220)
                    .focused($focused)
                    .onSubmit { commit() }
                Button("Choose…") { choose() }
                HelpButton(node: node)
            }
        }
        .onAppear { draft = node.value ?? "" }
        .onChange(of: node.value) { _, v in draft = v ?? "" }
        .onChange(of: focused) { _, now in if !now { commit() } }
        // A file dropped on this field goes into this entry (the window's own
        // drop target would put a stack into the first channel every time).
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard !isOutput, let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.set(node, to: url.path) }
            }
            return true
        }
    }

    private func commit() {
        if draft != (node.value ?? "") { model.set(node, to: draft) }
    }

    private func choose() {
        let url: URL?
        if isOutput {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = (draft as NSString).lastPathComponent
            if !draft.isEmpty { panel.directoryURL = URL(fileURLWithPath: draft).deletingLastPathComponent() }
            url = panel.runModal() == .OK ? panel.url : nil
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if !draft.isEmpty { panel.directoryURL = URL(fileURLWithPath: draft).deletingLastPathComponent() }
            url = panel.runModal() == .OK ? panel.url : nil
        }
        if let url {
            draft = url.path
            commit()
        }
    }
}
