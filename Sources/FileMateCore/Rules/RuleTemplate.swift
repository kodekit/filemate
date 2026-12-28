import Foundation

/// Starting points in the Add Rule menu. They are created switched off.
public enum RuleTemplate: String, CaseIterable, Identifiable, Sendable {
    case sortDownloads, organizeScreenshots, archiveOldFiles, renameInvoices, cleanTemporaryFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sortDownloads: "Sort Downloads"
        case .organizeScreenshots: "Organize Screenshots"
        case .archiveOldFiles: "Archive Old Files"
        case .renameInvoices: "Rename Invoices"
        case .cleanTemporaryFiles: "Clean Temporary Files"
        }
    }

    /// The folder the template is meant for, below the home folder.
    public var suggestedFolder: String {
        self == .organizeScreenshots ? "Desktop" : "Downloads"
    }

    public func makeRule(folder: WatchedFolder?, home: String = NSHomeDirectory()) -> Rule {
        let base = folder?.path ?? PathTools.join(home, suggestedFolder)
        var rule = Rule(folderID: folder?.id, name: title, isEnabled: false)
        switch self {
        case .sortDownloads:
            rule.details = "Move files by type to folders"
            rule.conditions = [Condition(.itemType)]
            rule.actions = [RuleAction(.move, destination: base, subfolder: "{kind}")]
        case .organizeScreenshots:
            rule.details = "Move screenshots to Pictures"
            rule.matchMode = .all
            rule.conditions = [Condition(.name, .startsWith, text: "Screenshot"), Condition(.kind, .equals, kind: .image)]
            rule.actions = [RuleAction(.move, destination: PathTools.join(home, "Pictures"), subfolder: "Screenshots/{year}-{month}", dateSource: .created)]
        case .archiveOldFiles:
            rule.details = "Compress files older than 30 days"
            rule.runsOnAdded = false
            rule.schedule = .day
            rule.conditions = [
                Condition(.dateModified, .olderThan, amount: 30, timeUnit: .days),
                Condition(.itemType), Condition(.kind, .notEquals, kind: .archive),
            ]
            rule.actions = [RuleAction(.compress, keepsOriginal: false), RuleAction(.move, destination: base, subfolder: "Archive")]
        case .renameInvoices:
            rule.details = "Rename using the date and original name"
            rule.conditions = [Condition(.name, .contains, text: "invoice"), Condition(.fileExtension, .equals, text: "pdf")]
            rule.actions = [RuleAction(.rename, pattern: "{date} {name}", dateSource: .modified), RuleAction(.addTags, tags: ["Invoice"])]
        case .cleanTemporaryFiles:
            rule.details = "Move *.tmp, *.log and *.cache to the Trash"
            rule.runsOnAdded = false
            rule.schedule = .day
            rule.conditions = [Condition(.name, .matches, text: "*.tmp, *.log, *.cache"), Condition(.dateModified, .olderThan, amount: 1, timeUnit: .days)]
            rule.actions = [RuleAction(.trash)]
        }
        return rule
    }
}
