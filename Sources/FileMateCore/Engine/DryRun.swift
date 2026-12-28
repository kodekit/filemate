import Foundation

public struct PlannedStep: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var type: ActionType
    /// What would happen, such as "Move to ~/Documents/Invoices/a.pdf".
    public var text: String
    public var warning: String?
}

public struct DryRunFile: Identifiable, Hashable, Sendable {
    public var path: String
    public var matches: Bool
    public var conditions: [ConditionResult]
    public var steps: [PlannedStep]
    public var id: String { path }
    public var name: String { PathTools.name(of: path) }
    public var hasWarning: Bool { steps.contains { $0.warning != nil } }
}

public struct DryRunReport: Sendable {
    /// Matching files first. Files that do not match are capped to keep the list light.
    public var files: [DryRunFile]
    public var matchCount: Int
    public var checkedCount: Int
}

/// Works out what a rule would do without touching any file. It remembers the names it has
/// already handed out, so two files that want the same name show up as a conflict.
struct DryRunner {
    let platform: any PlatformServices
    private var claimed: Set<String> = []
    private var vacated: Set<String> = []

    init(platform: any PlatformServices) { self.platform = platform }

    mutating func plan(_ rule: Rule, for item: FileItem, now: Date) -> [PlannedStep] {
        var current = item
        var steps: [PlannedStep] = []
        var tags: [String]?
        for action in rule.actions {
            var step = PlannedStep(id: action.id, type: action.type, text: action.type.title)
            var stops = false
            do {
                switch action.type {
                case .addTags, .removeTags:
                    let old = tags ?? platform.tags(at: item.path)
                    let wanted = Set(action.tags.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
                    let have = Set(old.map { $0.lowercased() })
                    let changes = action.type == .addTags ? !wanted.isSubset(of: have) : !wanted.isDisjoint(with: have)
                    step.text = action.summary + (changes ? "" : " (nothing to change)")
                    tags = action.type == .addTags ? old + action.tags.filter { !have.contains($0.lowercased()) }
                        : old.filter { !wanted.contains($0.lowercased()) }
                case .trash:
                    vacated.insert(key(current.path))
                    claimed.remove(key(current.path))
                    stops = true
                case .move, .copy, .rename, .compress:
                    stops = try planTarget(action, &current, &step, now)
                }
            } catch {
                step.warning = error.localizedDescription
                stops = true
            }
            steps.append(step)
            if stops { break }
        }
        return steps
    }

    /// - Returns: true when the rule would stop here for this file.
    private mutating func planTarget(_ action: RuleAction, _ current: inout FileItem, _ step: inout PlannedStep, _ now: Date) throws -> Bool {
        let target = try ActionTarget(action, item: current, now: now)
        let staysPut = target.path == current.path
        if action.type != .copy, staysPut {
            step.text = "\(action.type.title): nothing to change"
            return false
        }
        if let problem = ActionTarget.problem(with: target.directory, createsMissing: action.createsMissingFolders) { throw problem }

        var path = target.path
        let onlyCaseChanges = action.type == .rename && PathTools.isSame(path, current.path)
        if !onlyCaseChanges, isTaken(path) {
            switch action.conflictPolicy {
            case .skip:
                step.warning = "“\(target.name)” already exists, so this file would be skipped."
                return true
            case .replace:
                guard !PathTools.isSame(path, current.path) else {
                    throw FileMateError(.invalid, "“\(current.name)” cannot replace itself.")
                }
                step.warning = "“\(target.name)” already exists and would go to the Trash."
            case .renameIncoming:
                path = try FreeName.find(target.name, in: target.directory, isPlainFolder: target.isPlainFolder) { isTaken($0) }
                step.warning = "“\(target.name)” already exists, so a number is added."
            }
        }
        claimed.insert(key(path))
        switch action.type {
        case .rename: step.text = "Rename to \(PathTools.name(of: path))"
        case .compress: step.text = "Compress to \(PathTools.name(of: path))" + (action.keepsOriginal ? "" : " and trash the original")
        default: step.text = "\(action.type.title) to \(PathTools.abbreviated(path))"
        }
        let leaves = action.type == .move || action.type == .rename || (action.type == .compress && !action.keepsOriginal)
        if leaves {
            claimed.remove(key(current.path))
            if !onlyCaseChanges { vacated.insert(key(current.path)) }
            current = current.planned(at: path, asArchive: action.type == .compress)
        }
        return false
    }

    private func key(_ path: String) -> String { path.lowercased() }
    private func isTaken(_ path: String) -> Bool {
        if claimed.contains(key(path)) { return true }
        // An unreadable place counts as taken, which is the safe answer.
        return !vacated.contains(key(path)) && ((try? FileItem.read(path)) ?? nil) != nil
    }
}
