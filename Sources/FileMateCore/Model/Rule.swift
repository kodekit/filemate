import Foundation

/// A folder FileMate monitors.
public struct WatchedFolder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var path: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), path: String, isEnabled: Bool = true) {
        self.id = id
        self.path = path
        self.isEnabled = isEnabled
    }

    public var name: String { PathTools.name(of: path) }
}

/// How often a scheduled rule re-checks its folder. The raw value is in minutes.
public enum ScheduleInterval: Int, Codable, CaseIterable, Sendable {
    case quarterHour = 15
    case hour = 60
    case sixHours = 360
    case twelveHours = 720
    case day = 1440
    case week = 10080

    public var seconds: TimeInterval { TimeInterval(rawValue * 60) }

    public var title: String {
        switch self {
        case .quarterHour: "Every 15 minutes"
        case .hour: "Every 1 hour"
        case .sixHours: "Every 6 hours"
        case .twelveHours: "Every 12 hours"
        case .day: "Every day"
        case .week: "Every week"
        }
    }
}

public enum MatchMode: String, Codable, CaseIterable, Sendable {
    case all, any
}

/// When to look, what must match, and what to do about it.
public struct Rule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var folderID: UUID?
    public var name: String
    public var details: String
    public var isEnabled: Bool
    public var runsOnAdded: Bool
    public var runsOnModified: Bool
    /// `nil` when the rule is not scheduled.
    public var schedule: ScheduleInterval?
    public var includesSubfolders: Bool
    public var matchMode: MatchMode
    public var conditions: [Condition]
    public var actions: [RuleAction]

    public init(
        id: UUID = UUID(), folderID: UUID? = nil, name: String = "", details: String = "",
        isEnabled: Bool = true, runsOnAdded: Bool = true, runsOnModified: Bool = false,
        schedule: ScheduleInterval? = nil, includesSubfolders: Bool = false,
        matchMode: MatchMode = .all, conditions: [Condition] = [], actions: [RuleAction] = []
    ) {
        self.id = id
        self.folderID = folderID
        self.name = name
        self.details = details
        self.isEnabled = isEnabled
        self.runsOnAdded = runsOnAdded
        self.runsOnModified = runsOnModified
        self.schedule = schedule
        self.includesSubfolders = includesSubfolders
        self.matchMode = matchMode
        self.conditions = conditions
        self.actions = actions
    }

    // Missing keys fall back to defaults, so rules saved by an older version keep loading
    // after a field is added.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, default: UUID())
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        name = try c.value(.name, default: "")
        details = try c.value(.details, default: "")
        isEnabled = try c.value(.isEnabled, default: false)
        runsOnAdded = try c.value(.runsOnAdded, default: false)
        runsOnModified = try c.value(.runsOnModified, default: false)
        schedule = try c.decodeIfPresent(ScheduleInterval.self, forKey: .schedule)
        includesSubfolders = try c.value(.includesSubfolders, default: false)
        matchMode = try c.value(.matchMode, default: .all)
        conditions = try c.value(.conditions, default: [])
        actions = try c.value(.actions, default: [])
    }

    /// A copy with fresh identifiers, switched off so that it cannot act before it is reviewed.
    public func duplicated() -> Rule {
        var copy = self
        copy.id = UUID()
        copy.name = "\(name) copy"
        copy.isEnabled = false
        copy.conditions = conditions.map { var c = $0; c.id = UUID(); return c }
        copy.actions = actions.map { var a = $0; a.id = UUID(); return a }
        return copy
    }

    /// The user's description or, without one, a sentence built from the actions.
    public var summary: String {
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if actions.isEmpty { return "No actions yet" }
        return actions.map(\.summary).joined(separator: ", then ")
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}
