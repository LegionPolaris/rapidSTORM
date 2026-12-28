import Foundation

/// Replays a rapidSTORM settings file through the protocol.
///
/// A settings file is the job's option tree written as protocol lines
/// relative to the job (`in Input in ... in value set X`), which is exactly
/// what the engine's own loader feeds to a text-protocol root. Prefixing
/// each line with `in Car` sends it to the live job configuration instead.
/// Two kinds of line are adjusted on the way:
///  * an empty value for a choice (`FileType`, `InputMethod`, ...) is
///    skipped, because it would clear an auto-detected selection;
///  * an output name that is only a suffix (`.txt`, `-settings.txt`), as the
///    GUI writes when no basename was set, is sent empty so the engine
///    derives it from the basename again instead of taking it literally.
enum SettingsImport {
    struct Plan {
        var commands: [String] = []
        var skipped: [String] = []
    }

    static func plan(fileContents text: String, tree root: SimparmNode) -> Plan {
        var plan = Plan()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("in ") else { continue }
            guard let (path, command, value) = split(line) else { plan.skipped.append(line); continue }
            // The thread count was saved on the machine the settings came from;
            // the engine's own default is every core of this one.
            if path == ["CPUNumber", "value"] { plan.skipped.append(line); continue }
            let isEmptySet = command == "set" && value.isEmpty
            let leaf = path.last ?? ""
            let node = resolve(["Car"] + path.dropLast(), in: root)   // path ends with the attribute name
            if isEmptySet, path.count >= 2 {
                let entry = path[path.count - 2]
                if entry == "FileType" || node?.type == "ChoiceEntry" {
                    plan.skipped.append(line)
                    continue
                }
            }
            if command == "set", leaf == "value", path.count >= 2 {
                let entry = path[path.count - 2]
                if (entry == "ToFile" || entry == "SaveConfigFile"), !value.isEmpty, !value.contains("/") {
                    plan.commands.append("in Car " + path.map { "in \($0)" }.joined(separator: " ") + " set ")
                    continue
                }
            }
            plan.commands.append("in Car " + line)
        }
        return plan
    }

    /// Splits `in A in B in value set X` into (["A","B","value"], "set", "X").
    private static func split(_ line: String) -> ([String], String, String)? {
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
        guard let command = words.first, command == "set" || command == "unset" else { return nil }
        return (path, String(command), words.count > 1 ? String(words[1]) : "")
    }

    private static func resolve(_ path: [String], in root: SimparmNode) -> SimparmNode? {
        var node = root
        for name in path {
            guard let next = node.child(name) else { return nil }
            node = next
        }
        return node
    }
}
