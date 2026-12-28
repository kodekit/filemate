import Foundation

public struct RuleIssue: Hashable, Sendable {
    public enum Severity: Sendable { case error, warning }
    public enum Section: Sendable { case general, conditions, actions }
    public var severity: Severity
    public var section: Section
    public var message: String
}

/// Finds problems before a rule is saved. Errors block saving, warnings only inform.
public enum RuleValidator {
    public static func issues(in rule: Rule, folders: [WatchedFolder], otherRules: [Rule] = []) -> [RuleIssue] {
        var issues: [RuleIssue] = []
        func add(_ severity: RuleIssue.Severity, _ section: RuleIssue.Section, _ message: String) {
            issues.append(RuleIssue(severity: severity, section: section, message: message))
        }

        if rule.name.trimmingCharacters(in: .whitespaces).isEmpty { add(.error, .general, "Give the rule a name.") }
        let folder = folders.first { $0.id == rule.folderID }
        if folder == nil { add(.error, .general, "Choose a folder to watch.") }
        if !rule.runsOnAdded, !rule.runsOnModified, rule.schedule == nil {
            add(.warning, .general, "This rule only runs when you choose Run Now.")
        }

        if rule.conditions.isEmpty { add(.error, .conditions, "Add at least one condition.") }
        for condition in rule.conditions {
            if let problem = problem(in: condition) { add(.error, .conditions, problem) }
        }
        if rule.schedule == nil, rule.conditions.contains(where: { $0.attribute.isDate && $0.op == .olderThan }) {
            add(.warning, .conditions, "Files get older without changing. Turn on a schedule so that FileMate checks again later.")
        }

        if rule.actions.isEmpty { add(.error, .actions, "Add at least one action.") }
        for (index, action) in rule.actions.enumerated() {
            for problem in problems(in: action, rule: rule, folder: folder) { add(.error, .actions, problem) }
            if action.type == .trash, index < rule.actions.count - 1 {
                add(.error, .actions, "Move to Trash has to be the last action.")
            }
            if action.type.canConflict, action.conflictPolicy == .replace {
                add(.warning, .actions, "\(action.type.title) replaces files that have the same name. The replaced files go to the Trash.")
            }
        }
        if let folder, let other = returningRule(for: rule, folder: folder, folders: folders, otherRules: otherRules) {
            add(.warning, .actions, "“\(other.name)” moves files back to \(folder.name). Each rule handles a file only once per pass, but the two work against each other.")
        }
        return issues
    }

    /// Checks whether a folder may be watched at all.
    public static func folderProblem(_ path: String, existing: [WatchedFolder] = []) -> String? {
        let real = PathTools.canonical(path)
        let exact = ["/", "/private", "/var", "/private/var", "/etc", "/private/etc", "/tmp", "/private/tmp", "/Users", "/Volumes", "/Applications", "/opt", "/cores"]
        let trees = ["/System", "/Library", "/usr", "/bin", "/sbin", "/dev"]
        let library = PathTools.join(NSHomeDirectory(), "Library")
        let iCloud = PathTools.join(library, "Mobile Documents")
        if exact.contains(where: { PathTools.isSame($0, real) }) || trees.contains(where: { PathTools.isSameOrInside(real, $0) })
            || (PathTools.isSameOrInside(real, library) && !PathTools.isSameOrInside(real, iCloud)) {
            return "“\(PathTools.name(of: real))” belongs to macOS. Changing files there could break apps, so FileMate does not watch it."
        }
        if existing.contains(where: { PathTools.isSame($0.path, real) }) { return "This folder is already in the list." }
        return nil
    }

    private static func problem(in condition: Condition) -> String? {
        let title = condition.attribute.title
        guard condition.attribute.operators.contains(condition.op) else { return "\(title) cannot use “\(condition.op.title)”." }
        switch condition.attribute {
        case .name, .fileExtension, .tag, .source:
            return condition.textValues.isEmpty ? "\(title) needs a value." : nil
        case .size:
            let valid = condition.number.isFinite && condition.upperNumber.isFinite && condition.number >= 0 && condition.upperNumber >= 0
            return valid ? nil : "\(title) needs a number that is not negative."
        case .dateAdded, .dateCreated, .dateModified:
            let usesAmount = condition.op == .withinLast || condition.op == .olderThan
            return usesAmount && !(1...100_000).contains(condition.amount) ? "\(title) needs a number of at least 1." : nil
        case .kind, .itemType: return nil
        }
    }

    private static func problems(in action: RuleAction, rule: Rule, folder: WatchedFolder?) -> [String] {
        switch action.type {
        case .move, .copy:
            guard !action.destination.isEmpty else { return ["Choose a destination folder for \(action.type.title)."] }
            guard action.destination.hasPrefix("/") else { return ["The destination has to be a full path."] }
            var problems: [String] = []
            if !action.subfolder.isEmpty {
                do {
                    // Trying it with sample values also finds "..", which would leave the destination.
                    _ = try NamePattern(action.subfolder).folderNames(.sample)
                } catch { problems.append("Subfolder: \(error.localizedDescription)") }
            }
            if let folder {
                let target = PathTools.canonical(action.destination)
                let watched = PathTools.canonical(folder.path)
                if PathTools.isSame(target, watched), action.subfolder.isEmpty {
                    problems.append("The destination is the watched folder itself. Choose another one.")
                } else if rule.includesSubfolders, PathTools.isSameOrInside(target, watched) {
                    problems.append("The destination is inside the watched folder, so the rule would process its own output. Turn off “Include subfolders” or choose another destination.")
                }
            }
            return problems
        case .rename:
            do {
                let pattern = try NamePattern(action.pattern)
                _ = try pattern.fileName(.sample)
                return []
            } catch { return ["Rename: \(error.localizedDescription)"] }
        case .addTags, .removeTags:
            return action.tags.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } ? ["Enter at least one tag."] : []
        case .compress, .trash: return []
        }
    }

    /// Another enabled rule that moves files from this rule's destination back to its folder.
    private static func returningRule(for rule: Rule, folder: WatchedFolder, folders: [WatchedFolder], otherRules: [Rule]) -> Rule? {
        let targets = rule.actions.filter { $0.type.usesDestination && $0.subfolder.isEmpty }.map { PathTools.canonical($0.destination) }
        return otherRules.first { other in
            guard other.id != rule.id, other.isEnabled, let source = folders.first(where: { $0.id == other.folderID }),
                  targets.contains(where: { PathTools.isSame($0, source.path) }) else { return false }
            return other.actions.contains { $0.type.usesDestination && PathTools.isSame(PathTools.canonical($0.destination), folder.path) }
        }
    }
}

extension NamePattern.Values {
    static var sample: Self { .init(stem: "Example", ext: "pdf", kind: .document, date: Date()) }
}

/// The live preview below a pattern field.
public enum PatternPreview {
    public static func fileName(for action: RuleAction, sample: String = "Example.pdf", now: Date = Date()) -> Result<String, FileMateError> {
        let parts = PathTools.split(sample)
        let values = NamePattern.Values(stem: parts.stem, ext: parts.ext, kind: .of(name: sample, isFolder: false), date: now)
        do { return .success(try NamePattern(action.pattern).fileName(values)) } catch {
            return .failure(error as? FileMateError ?? .init(.invalid, error.localizedDescription))
        }
    }

    public static func folder(for action: RuleAction, sample: String = "Example.pdf", now: Date = Date()) -> Result<String, FileMateError> {
        let values = NamePattern.Values(stem: PathTools.split(sample).stem, ext: "pdf", kind: .document, date: now)
        do {
            let names = try NamePattern(action.subfolder).folderNames(values)
            return .success(([PathTools.abbreviated(action.destination)] + names).joined(separator: "/"))
        } catch {
            return .failure(error as? FileMateError ?? .init(.invalid, error.localizedDescription))
        }
    }
}
