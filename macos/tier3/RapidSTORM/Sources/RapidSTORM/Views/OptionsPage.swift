import SwiftUI

/// The job options as one page, laid out like the classic window: every
/// option group in its own box, one under the other, with a short list on
/// the left that jumps to a group.
struct OptionsPage: View {
    @Environment(EngineModel.self) private var model
    let config: SimparmNode
    @State private var current: String?
    @State private var target: String?
    @State private var showStack = false

    private var groups: [SimparmNode] { config.children.filter { $0.isGroup && model.hasContent($0) } }
    private var general: [SimparmNode] { config.children.filter { $0.isEntry && $0.name != "Run" && model.isVisible($0) } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(groups) { group in
                    jump(group.title, id: group.name, icon: icon(for: group.name))
                }
                if !general.isEmpty {
                    jump("General", id: "General", icon: "gearshape")
                }
                Spacer()
                Text("Drop a stack or a settings file anywhere on this window.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 190)
            Divider()
            ScrollViewReader { proxy in
                Form {
                    ForEach(groups) { group in
                        Section {
                            if group.name == "Output" { OutputFilesBox(config: config) }
                            GroupBody(node: group)
                            if group.name == "Input", let input = config.descendant(named: "InputFile")?.value, !input.isEmpty,
                               ["tif", "tiff"].contains((input as NSString).pathExtension.lowercased()) {
                                DisclosureGroup(isExpanded: $showStack) {
                                    if showStack { StackPreviewView(path: input) }
                                } label: {
                                    Text("Preview the stack").fontWeight(.medium)
                                }
                            }
                        } header: {
                            SectionHeader(title: group.title)
                        }
                        .id(group.name)
                    }
                    if !general.isEmpty {
                        Section {
                            ForEach(general) { EntryRow(node: $0) }
                        } header: {
                            SectionHeader(title: "General")
                        }
                        .id("General")
                    }
                }
                .formStyle(.grouped)
                .onChange(of: target) { _, id in
                    guard let id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                    target = nil
                }
            }
        }
        .navigationTitle("Job options")
    }

    private func jump(_ title: String, id: String, icon: String) -> some View {
        let selected = (current ?? groups.first?.name) == id
        return Button {
            current = id
            target = id
        } label: {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? AnyShapeStyle(.selection.opacity(0.25)) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Scroll to \(title)")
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

/// A box's header in the classic style: small capitals.
struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .kerning(0.6)
            .foregroundStyle(.secondary)
    }
}
