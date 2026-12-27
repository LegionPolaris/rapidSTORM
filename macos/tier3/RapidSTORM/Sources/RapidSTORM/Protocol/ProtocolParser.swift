import Foundation

/// Turns the engine's line protocol into changes of a `SimparmNode` tree.
///
/// The stream has three shapes:
///  * `declare <Type>` ... `name <n>` ... `<attr> set <v>` / `<attr> unset` ...
///    nested declares ... `end` — a block that creates a node. A block may be
///    prefixed with a path: `in A in B declare <Type>`.
///  * `in A in B in <attr> set <v>` / `... unset` — an attribute change.
///  * `in A in B remove <n>` — a child removal.
/// Everything else (`attach`, `quit`, `ack`, comments, status lines) is logged.
@MainActor final class ProtocolParser {
    let root: SimparmNode
    var onMessage: ((SimparmMessage) -> Void)?
    var onLog: ((String) -> Void)?
    var onAttached: (() -> Void)?
    var onAck: ((Int) -> Void)?
    /// A node that just got its name and joined the tree (jobs appear this way).
    var onNodeAdded: ((SimparmNode) -> Void)?
    /// A node's `value` attribute was set by the engine.
    var onValueChanged: ((SimparmNode) -> Void)?

    private var stack: [SimparmNode] = []
    private var message: SimparmMessage?

    init(root: SimparmNode) { self.root = root }

    func feed(_ line: String) {
        if message != nil { feedMessage(line); return }
        if !stack.isEmpty { feedBlock(line); return }

        if line.isEmpty || line.hasPrefix("#") { onLog?(line); return }

        var rest = Substring(line)
        var path: [String] = []
        while rest.hasPrefix("in ") {
            rest = rest.dropFirst(3)
            let name = rest.prefix { $0 != " " }
            path.append(String(name))
            rest = rest.dropFirst(name.count)
            if rest.hasPrefix(" ") { rest = rest.dropFirst() }
        }
        let words = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let command = words.first.map(String.init) ?? ""
        let argument = words.count > 1 ? String(words[1]) : ""

        switch command {
        case "declare":
            if argument == "simparmMessage" {
                message = SimparmMessage()
            } else {
                guard let parent = resolve(path) else { return }
                stack.append(SimparmNode(name: "", type: argument, parent: parent))
            }
        case "remove":
            guard let parent = resolve(path) else { return }
            parent.children.removeAll { $0.name == argument }
        case "set", "unset":
            guard let attribute = path.last, let node = resolve(Array(path.dropLast())) else {
                // A bare `<attr> set <v>` line at top level is an attribute of the root.
                if path.isEmpty { setRootAttribute(line) }
                return
            }
            node.attributes[attribute] = (command == "set") ? argument : .some(nil)
            if attribute == "value" { onValueChanged?(node) }
        default:
            if path.isEmpty, words.count > 1,
               let second = argument.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).first,
               second == "set" || second == "unset" {
                setRootAttribute(line)
            } else {
                if line == "attach" { onAttached?() }
                if words.first == "ack", words.count == 2, let n = Int(words[1]) { onAck?(n) }
                onLog?(line)
            }
        }
    }

    private func setRootAttribute(_ line: String) {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let key = String(parts[0])
        if parts[1] == "set" {
            root.attributes[key] = parts.count > 2 ? String(parts[2]) : ""
        } else {
            root.attributes[key] = .some(nil)
        }
    }

    private func feedBlock(_ line: String) {
        guard let current = stack.last else { return }
        if line == "end" {
            stack.removeLast()
            if current.name.isEmpty { onLog?("dropped unnamed \(current.type)") }
            return
        }
        if line.hasPrefix("declare ") {
            stack.append(SimparmNode(name: "", type: String(line.dropFirst(8)), parent: current))
            return
        }
        if current.name.isEmpty, line.hasPrefix("name ") {
            current.name = String(line.dropFirst(5))
            if let parent = current.parent {
                parent.children.removeAll { $0.name == current.name }
                parent.children.append(current)
                onNodeAdded?(current)
            }
            return
        }
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { onLog?("odd line in block: \(line)"); return }
        let key = String(parts[0])
        switch parts[1] {
        case "set": current.attributes[key] = parts.count > 2 ? String(parts[2]) : ""
        case "unset": current.attributes[key] = .some(nil)
        default: onLog?("odd line in block: \(line)")
        }
    }

    private func feedMessage(_ line: String) {
        guard var m = message else { return }
        if line == "end" {
            message = nil
            onMessage?(m)
            return
        }
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let value = parts.count > 2 ? String(parts[2]) : ""
        switch parts[0] {
        case "title": m.title = value
        case "message": m.message = value
        case "severity": m.severity = value
        case "options": m.options = value
        default: break
        }
        message = m
    }

    private func resolve(_ path: [String]) -> SimparmNode? {
        var node = root
        for name in path {
            guard let next = node.child(name) else {
                onLog?("unknown node \(path.joined(separator: "/"))")
                return nil
            }
            node = next
        }
        return node
    }
}
