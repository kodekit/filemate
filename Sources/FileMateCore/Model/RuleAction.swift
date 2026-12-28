import Foundation

public enum ActionType: String, Codable, CaseIterable, Sendable {
    case move, copy, rename, addTags, removeTags, compress, trash

    public var title: String {
        switch self {
        case .move: "Move"
        case .copy: "Copy"
        case .rename: "Rename"
        case .addTags: "Add Finder tags"
        case .removeTags: "Remove Finder tags"
        case .compress: "Compress"
        case .trash: "Move to Trash"
        }
    }

    public var usesDestination: Bool { self == .move || self == .copy }
    /// Whether the action can meet a file that already has the wanted name.
    public var canConflict: Bool { usesDestination || self == .rename || self == .compress }
}

/// What to do when the target name is taken. Nothing is ever overwritten without a trace:
/// `.replace` puts the existing item in the Trash first.
public enum ConflictPolicy: String, Codable, CaseIterable, Sendable {
    case renameIncoming, skip, replace

    public var title: String {
        switch self {
        case .renameIncoming: "Rename incoming item"
        case .skip: "Skip"
        case .replace: "Replace existing item"
        }
    }
}

/// Which date the date tokens use.
public enum DateSource: String, Codable, CaseIterable, Sendable {
    case now, modified, created

    public var title: String {
        switch self {
        case .now: "Today"
        case .modified: "Date modified"
        case .created: "Date created"
        }
    }
}

/// One step of a rule. Only the settings that the type uses are read.
public struct RuleAction: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var type: ActionType
    public var destination: String
    /// Optional pattern below `destination`, such as "{year}/{month}".
    public var subfolder: String
    public var createsMissingFolders: Bool
    public var conflictPolicy: ConflictPolicy
    public var pattern: String
    public var dateSource: DateSource
    public var tags: [String]
    /// Compress only. When false, the original goes to the Trash and later steps act on the archive.
    public var keepsOriginal: Bool

    public init(
        id: UUID = UUID(), _ type: ActionType = .move, destination: String = "", subfolder: String = "",
        createsMissingFolders: Bool = true, conflictPolicy: ConflictPolicy = .renameIncoming,
        pattern: String = "{name}", dateSource: DateSource = .now, tags: [String] = [], keepsOriginal: Bool = true
    ) {
        self.id = id
        self.type = type
        self.destination = destination
        self.subfolder = subfolder
        self.createsMissingFolders = createsMissingFolders
        self.conflictPolicy = conflictPolicy
        self.pattern = pattern
        self.dateSource = dateSource
        self.tags = tags
        self.keepsOriginal = keepsOriginal
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, default: UUID())
        type = try c.decode(ActionType.self, forKey: .type)
        destination = try c.value(.destination, default: "")
        subfolder = try c.value(.subfolder, default: "")
        createsMissingFolders = try c.value(.createsMissingFolders, default: false)
        conflictPolicy = try c.value(.conflictPolicy, default: .renameIncoming)
        pattern = try c.value(.pattern, default: "{name}")
        dateSource = try c.value(.dateSource, default: .now)
        tags = try c.value(.tags, default: [])
        keepsOriginal = try c.value(.keepsOriginal, default: true)
    }

    public var summary: String {
        switch type {
        case .move, .copy:
            let folder = destination.isEmpty ? "…" : PathTools.name(of: destination)
            return "\(type.title) to \(subfolder.isEmpty ? folder : "\(folder)/\(subfolder)")"
        case .rename: return "Rename to \(pattern)"
        case .addTags: return "Add tag \(tags.joined(separator: ", "))"
        case .removeTags: return "Remove tag \(tags.joined(separator: ", "))"
        case .compress: return keepsOriginal ? "Compress to ZIP" : "Compress to ZIP and trash the original"
        case .trash: return "Move to Trash"
        }
    }
}
