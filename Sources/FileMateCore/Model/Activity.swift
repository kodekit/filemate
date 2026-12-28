import Foundation

public enum ActivityStatus: String, Codable, CaseIterable, Sendable {
    case successful, skipped, failed
}

/// What one step changed, with enough detail to reverse it safely.
public struct OperationRecord: Codable, Hashable, Sendable {
    public var type: ActionType
    public var originalPath: String
    public var resultPath: String
    /// The state of the result right after the step. Undo refuses if it no longer fits.
    public var resultFingerprint: Fingerprint?
    public var previousTags: [String]?
    public var newTags: [String]?
    /// Where the item that was in the way went, for the "replace" policy.
    public var replacedItemInTrash: String?
    /// Where the original went when Compress did not keep it.
    public var originalInTrash: String?
}

/// One line in Activity: one step of one rule on one file.
public struct ActivityEntry: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Shared by all steps that a rule performed on the same file.
    public var runID: UUID
    public var date: Date
    public var ruleID: UUID
    public var ruleName: String
    public var action: ActionType
    /// The position of the step in its rule, so that Retry can continue there.
    public var step: Int
    public var status: ActivityStatus
    public var originalPath: String
    public var resultPath: String?
    public var message: String
    public var operation: OperationRecord?
    public var isUndone: Bool

    public var fileName: String { PathTools.name(of: originalPath) }
    public var canUndo: Bool { status == .successful && operation != nil && !isUndone }
}

public enum LogLevel: String, Codable, CaseIterable, Sendable {
    case info, warning, error
}

public struct LogEntry: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var date: Date
    public var level: LogLevel
    public var message: String
    public var context: String
}
