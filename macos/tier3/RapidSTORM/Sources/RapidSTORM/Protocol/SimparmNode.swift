import Foundation
import Observation

/// One node of the simparm tree the engine declares over its text protocol:
/// a group (`Set`, `Object`) or an entry (`IntegerEntry`, `ChoiceEntry`, ...).
/// Attribute values are kept verbatim; a `nil` value means "unset".
@Observable final class SimparmNode: Identifiable {
    let id = UUID()
    var name: String
    let type: String
    weak var parent: SimparmNode?
    var attributes: [String: String?] = [:]
    var children: [SimparmNode] = []

    init(name: String, type: String, parent: SimparmNode?) {
        self.name = name
        self.type = type
        self.parent = parent
    }

    /// Names from the root's child down to this node, as the protocol addresses it.
    var path: [String] {
        guard let parent else { return [] }
        return parent.path + [name]
    }

    func attr(_ key: String) -> String? { attributes[key] ?? nil }
    var desc: String { attr("desc") ?? "" }
    var help: String { attr("help") ?? "" }
    /// The help cut to its first sentence, for tooltips; the full text is in the ⓘ popover.
    var hint: String {
        let text = help.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let end = text.range(of: #"[.!?](\s|$)"#, options: .regularExpression) else { return text }
        let first = String(text[..<end.lowerBound]) + "."
        return first.count < text.count - 1 ? first + " (ⓘ for more)" : first
    }
    var viewable: Bool { attr("viewable") != "false" }
    var editable: Bool { attr("editable") != "false" }
    var userLevel: Int { Int(attr("userLevel") ?? "10") ?? 10 }
    var value: String? { attr("value") }
    var isOptional: Bool { attr("is_optional") == "true" }
    var showTabbed: Bool { attr("showTabbed") == "true" }
    var unit: String { attr("unit_symbol") ?? "" }
    var rows: Int { Int(attr("rows") ?? "1") ?? 1 }
    var columns: Int { Int(attr("columns") ?? "1") ?? 1 }

    var isGroup: Bool { type == "Set" || type == "Object" }
    var isEntry: Bool { type.hasSuffix("Entry") }

    /// A readable title: the description, or the description of a lone child, or the name.
    var title: String {
        if !desc.isEmpty { return desc }
        if let known = SimparmNode.knownTitles[name] { return known }
        let named = children.filter { !$0.desc.isEmpty }
        if named.count == 1 { return named[0].desc }
        if let first = firstDescendant(where: { !$0.desc.isEmpty && $0.isGroup }) { return first.desc }
        return name
    }

    /// The title to show as a section header, or nil for an undescribed group.
    var headerTitle: String? {
        if !desc.isEmpty { return desc }
        return SimparmNode.knownTitles[name]
    }

    /// A single entry that stands for this whole group, when the group holds
    /// nothing else and shares its description (e.g. a lone check box).
    func soleEntry(at userLevel: Int) -> SimparmNode? {
        let shown = children.filter { $0.hasVisibleEntries(at: userLevel) }
        guard shown.count == 1, shown[0].isEntry, shown[0].desc == desc else { return nil }
        return shown[0]
    }

    /// Groups the engine declares without a description.
    static let knownTitles = ["Output": "Output options", "Car": "Job options"]

    /// Whether anything in this subtree could be shown at `userLevel`.
    func hasVisibleEntries(at userLevel: Int) -> Bool {
        guard viewable, self.userLevel <= userLevel else { return false }
        if isEntry { return true }
        return children.contains { $0.hasVisibleEntries(at: userLevel) }
    }

    func child(_ name: String) -> SimparmNode? { children.first { $0.name == name } }

    func isDescendant(of ancestor: SimparmNode) -> Bool {
        var n = parent
        while let current = n {
            if current === ancestor { return true }
            n = current.parent
        }
        return false
    }

    func descendant(named name: String) -> SimparmNode? {
        for c in children {
            if c.name == name { return c }
            if let d = c.descendant(named: name) { return d }
        }
        return nil
    }

    func descendants(ofType type: String) -> [SimparmNode] {
        children.flatMap { ($0.type == type ? [$0] : []) + $0.descendants(ofType: type) }
    }

    /// The first descendant for which `predicate` holds, depth first.
    func descendants(where predicate: (SimparmNode) -> Bool) -> [SimparmNode] {
        children.flatMap { c in (predicate(c) ? [c] : []) + c.descendants(where: predicate) }
    }

    func firstDescendant(where predicate: (SimparmNode) -> Bool) -> SimparmNode? {
        for c in children {
            if predicate(c) { return c }
            if let d = c.firstDescendant(where: predicate) { return d }
        }
        return nil
    }
}

struct SimparmMessage: Identifiable {
    let id = UUID()
    var title = ""
    var message = ""
    var severity = ""
    var options = ""
}
