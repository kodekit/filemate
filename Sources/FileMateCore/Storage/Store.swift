import Foundation

public struct Preferences: Codable, Equatable, Sendable {
    public var isPaused = false
    public var notifiesOnFailure = true
    public var notifiesOnSuccess = false
    /// Seconds without change before a file counts as finished.
    public var settleSeconds = 3
    public var retentionDays = 30

    public init() {}

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Preferences()
        isPaused = try c.value(.isPaused, default: standard.isPaused)
        notifiesOnFailure = try c.value(.notifiesOnFailure, default: standard.notifiesOnFailure)
        notifiesOnSuccess = try c.value(.notifiesOnSuccess, default: standard.notifiesOnSuccess)
        settleSeconds = try c.value(.settleSeconds, default: standard.settleSeconds)
        retentionDays = try c.value(.retentionDays, default: standard.retentionDays)
    }
}

/// What the engine remembers about a file it has already seen.
struct KnownItem: Equatable {
    var size: Int64
    var modified: Int64
    var changed: Int64
    /// Tells tag changes apart from other metadata changes that do not matter.
    var tags: String
}

/// All local data: folders, rules, preferences, activity, logs and the engine's memory.
/// Safe to use from any thread.
public final class Store: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let db: Database

    /// Opens or creates the database. Only the current user can read the folder it is in.
    public init(directory: String) throws {
        let files = FileManager.default
        try files.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
        db = try Database(path: PathTools.join(directory, "filemate.sqlite"))
        try migrate()
    }

    private func sync<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// Each step runs once, in order. Add a step for a new version and never edit an old one.
    private func migrate() throws {
        let steps = ["""
            CREATE TABLE settings (key TEXT PRIMARY KEY, value BLOB NOT NULL);
            CREATE TABLE folders (id TEXT PRIMARY KEY, path TEXT NOT NULL, enabled INTEGER NOT NULL,
                position INTEGER NOT NULL, root_inode INTEGER, depth INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE rules (id TEXT PRIMARY KEY, position INTEGER NOT NULL, body BLOB NOT NULL, last_run REAL);
            CREATE TABLE known (folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE, parent TEXT NOT NULL,
                name TEXT NOT NULL, size INTEGER NOT NULL, modified INTEGER NOT NULL, changed INTEGER NOT NULL,
                tags TEXT NOT NULL, PRIMARY KEY (folder_id, parent, name)) WITHOUT ROWID;
            CREATE TABLE handled (rule_id TEXT NOT NULL REFERENCES rules(id) ON DELETE CASCADE, path TEXT NOT NULL,
                size INTEGER NOT NULL, modified INTEGER NOT NULL, failed INTEGER NOT NULL, PRIMARY KEY (rule_id, path)) WITHOUT ROWID;
            CREATE TABLE outputs (rule_id TEXT NOT NULL REFERENCES rules(id) ON DELETE CASCADE, path TEXT NOT NULL,
                PRIMARY KEY (rule_id, path)) WITHOUT ROWID;
            CREATE TABLE activity (id TEXT PRIMARY KEY, run_id TEXT NOT NULL, date REAL NOT NULL, rule_id TEXT NOT NULL,
                rule_name TEXT NOT NULL, action TEXT NOT NULL, status TEXT NOT NULL, original_path TEXT NOT NULL,
                result_path TEXT, message TEXT NOT NULL, operation BLOB, undone INTEGER NOT NULL DEFAULT 0, step INTEGER NOT NULL);
            CREATE INDEX activity_date ON activity(date);
            CREATE INDEX activity_run ON activity(run_id);
            CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, date REAL NOT NULL, level TEXT NOT NULL,
                message TEXT NOT NULL, context TEXT NOT NULL);
            CREATE INDEX logs_date ON logs(date);
            """]
        let version = Int(try db.query("PRAGMA user_version") { $0.integer(0) }.first ?? 0)
        guard version <= steps.count else {
            throw FileMateError(.invalid, "FileMate's data was saved by a newer version of the app. Please update FileMate.")
        }
        for index in version..<steps.count {
            try db.transaction {
                try db.script(steps[index])
                try db.script("PRAGMA user_version = \(index + 1)")
            }
        }
    }

    // MARK: Preferences

    public var preferences: Preferences {
        get {
            sync {
                (try? db.query("SELECT value FROM settings WHERE key = 'preferences'") { $0.data(0) })?
                    .first.flatMap { $0 }.flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
            }
        }
        set {
            sync {
                guard let data = try? JSONEncoder().encode(newValue) else { return }
                try? db.run("INSERT OR REPLACE INTO settings VALUES ('preferences', ?)", [.blob(data)])
            }
        }
    }

    // MARK: Folders

    public func folders() throws -> [WatchedFolder] {
        try sync {
            try db.query("SELECT id, path, enabled FROM folders ORDER BY position") {
                WatchedFolder(id: $0.uuid(0) ?? UUID(), path: $0.text(1) ?? "", isEnabled: $0.bool(2))
            }
        }
    }

    public func save(_ folder: WatchedFolder) throws {
        try sync {
            try db.run("""
                INSERT INTO folders (id, path, enabled, position) VALUES (?, ?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM folders))
                ON CONFLICT(id) DO UPDATE SET path = excluded.path, enabled = excluded.enabled
                """, [.text(folder.id.uuidString), .text(folder.path), .bool(folder.isEnabled)])
        }
    }

    /// Removes the folder from FileMate. Its rules stay, switched off and without a folder.
    public func deleteFolder(_ id: UUID) throws {
        try sync {
            try db.transaction {
                for var rule in try rules() where rule.folderID == id {
                    rule.folderID = nil
                    rule.isEnabled = false
                    try save(rule)
                }
                try db.run("DELETE FROM folders WHERE id = ?", [.text(id.uuidString)])
            }
        }
    }

    // MARK: Rules

    public func rules() throws -> [Rule] {
        try sync {
            try db.query("SELECT body FROM rules ORDER BY position") { row in
                try JSONDecoder().decode(Rule.self, from: row.data(0) ?? Data())
            }
        }
    }

    /// Updates the rule, or adds it at the end.
    public func save(_ rule: Rule) throws {
        try sync {
            try db.run("""
                INSERT INTO rules (id, position, body) VALUES (?, (SELECT COALESCE(MAX(position), 0) + 1 FROM rules), ?)
                ON CONFLICT(id) DO UPDATE SET body = excluded.body
                """, [.text(rule.id.uuidString), .blob(try JSONEncoder().encode(rule))])
        }
    }

    public func deleteRule(_ id: UUID) throws {
        try sync { try db.run("DELETE FROM rules WHERE id = ?", [.text(id.uuidString)]) }
    }

    public func setRuleOrder(_ ids: [UUID]) throws {
        try sync {
            try db.transaction {
                for (index, id) in ids.enumerated() {
                    try db.run("UPDATE rules SET position = ? WHERE id = ?", [.integer(Int64(index)), .text(id.uuidString)])
                }
            }
        }
    }

    func lastRun(of rule: UUID) throws -> Date? {
        try sync {
            try db.query("SELECT last_run FROM rules WHERE id = ? AND last_run IS NOT NULL", [.text(rule.uuidString)]) { $0.date(0) }.first
        }
    }

    func setLastRun(_ date: Date?, of rule: UUID) throws {
        try sync { try db.run("UPDATE rules SET last_run = ? WHERE id = ?", [date.map(SQLValue.date) ?? .null, .text(rule.uuidString)]) }
    }

    // MARK: Engine memory

    /// How a folder was last recorded: which folder it was, and how deep.
    struct Baseline: Equatable {
        enum Depth: Int64 { case none, shallow, deep }
        var rootInode: UInt64
        var depth: Depth
    }

    func baseline(of folder: UUID) throws -> Baseline? {
        try sync {
            try db.query("SELECT root_inode, depth FROM folders WHERE id = ? AND root_inode IS NOT NULL", [.text(folder.uuidString)]) {
                Baseline(rootInode: UInt64(bitPattern: $0.integer(0)), depth: .init(rawValue: $0.integer(1)) ?? .none)
            }.first
        }
    }

    func setBaseline(_ baseline: Baseline?, of folder: UUID) throws {
        try sync {
            try db.run("UPDATE folders SET root_inode = ?, depth = ? WHERE id = ?", [
                baseline.map { .integer(Int64(bitPattern: $0.rootInode)) } ?? .null,
                .integer(baseline?.depth.rawValue ?? 0), .text(folder.uuidString),
            ])
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try sync { try db.transaction(body) }
    }

    func known(in folder: UUID, parent: String) throws -> [String: KnownItem] {
        try sync {
            let rows = try db.query("SELECT name, size, modified, changed, tags FROM known WHERE folder_id = ? AND parent = ?",
                                    [.text(folder.uuidString), .text(Self.key(parent))]) {
                ($0.text(0) ?? "", KnownItem(size: $0.integer(1), modified: $0.integer(2), changed: $0.integer(3), tags: $0.text(4) ?? ""))
            }
            return Dictionary(rows, uniquingKeysWith: { first, _ in first })
        }
    }

    func setKnown(_ item: KnownItem, path: String, in folder: UUID) throws {
        try sync {
            try db.run("INSERT OR REPLACE INTO known VALUES (?, ?, ?, ?, ?, ?, ?)", [
                .text(folder.uuidString), .text(Self.key(PathTools.parent(of: path))), .text(Self.key(PathTools.name(of: path))),
                .integer(item.size), .integer(item.modified), .integer(item.changed), .text(item.tags),
            ])
        }
    }

    /// Forgets a path and, if it was a folder, everything below it.
    func forget(_ path: String, in folder: UUID) throws {
        try sync {
            let key = Self.key(path), id = SQLValue.text(folder.uuidString)
            try db.run("DELETE FROM known WHERE folder_id = ? AND parent = ? AND name = ?",
                       [id, .text(PathTools.parent(of: key)), .text(PathTools.name(of: key))])
            // "0" is the character after "/", so this range is exactly the paths below the folder.
            try db.run("DELETE FROM known WHERE folder_id = ? AND (parent = ? OR (parent >= ? AND parent < ?))",
                       [id, .text(key), .text(key + "/"), .text(key + "0")])
            try db.run("DELETE FROM handled WHERE path = ?", [.text(key)])
        }
    }

    func forgetAll(in folder: UUID, below root: String? = nil) throws {
        try sync {
            if let root {
                try db.run("DELETE FROM known WHERE folder_id = ? AND parent <> ?", [.text(folder.uuidString), .text(Self.key(root))])
            } else {
                try db.run("DELETE FROM known WHERE folder_id = ?", [.text(folder.uuidString)])
            }
        }
    }

    func isHandled(_ item: FileItem, by rule: UUID) throws -> Bool {
        try sync {
            try !db.query("SELECT 1 FROM handled WHERE rule_id = ? AND path = ? AND size = ? AND modified = ?", [
                .text(rule.uuidString), .text(Self.key(item.path)), .integer(item.size), .integer(item.modifiedNanoseconds),
            ]) { _ in true }.isEmpty
        }
    }

    func setHandled(_ item: FileItem, by rule: UUID, result: HandledResult) throws {
        try sync {
            // A rule can be deleted while its last file is still being processed.
            try db.run("""
                INSERT OR REPLACE INTO handled SELECT ?1, ?2, ?3, ?4, ?5 WHERE EXISTS (SELECT 1 FROM rules WHERE id = ?1)
                """, [.text(rule.uuidString), .text(Self.key(item.path)), .integer(item.size), .integer(item.modifiedNanoseconds), .integer(result.rawValue)])
        }
    }

    enum HandledResult: Int64 {
        case done = 0, failed = 1
        /// The destination was missing and nothing was changed yet, so a new attempt is safe.
        case blocked = 2
    }

    /// Lets scheduled rules try again where they failed, and makes files whose destination was
    /// missing look new so that they are picked up again.
    func clearFailures() throws {
        try transaction {
            try db.run("DELETE FROM known WHERE parent || '/' || name IN (SELECT path FROM handled WHERE failed = 2)")
            try db.run("DELETE FROM handled WHERE failed <> 0")
        }
    }

    /// Folders that rules have put files into. The engine never treats them as items to process.
    func outputFolders() throws -> Set<String> {
        try sync { Set(try db.query("SELECT path FROM outputs") { $0.text(0) ?? "" }) }
    }

    func addOutputFolder(_ path: String, of rule: UUID) throws {
        try sync {
            try db.run("INSERT OR IGNORE INTO outputs SELECT ?1, ?2 WHERE EXISTS (SELECT 1 FROM rules WHERE id = ?1)",
                       [.text(rule.uuidString), .text(path)])
        }
    }

    /// Unicode has two spellings for letters like "é", and disks differ in which one they return.
    private static func key(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }

    // MARK: Activity

    private static let activityColumns =
        "id, run_id, date, rule_id, rule_name, action, status, original_path, result_path, message, operation, undone, step"

    func add(_ entry: ActivityEntry) throws {
        try sync {
            try db.run("INSERT INTO activity (\(Self.activityColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", [
                .text(entry.id.uuidString), .text(entry.runID.uuidString), .date(entry.date), .text(entry.ruleID.uuidString),
                .text(entry.ruleName), .text(entry.action.rawValue), .text(entry.status.rawValue), .text(entry.originalPath),
                .optional(entry.resultPath), .text(entry.message),
                try entry.operation.map { .blob(try JSONEncoder().encode($0)) } ?? .null, .bool(entry.isUndone), .integer(Int64(entry.step)),
            ])
        }
    }

    /// Newest first.
    public func activity(status: ActivityStatus? = nil, ruleID: UUID? = nil, search: String = "", limit: Int = 500) throws -> [ActivityEntry] {
        try sync {
            var tests = ["1"], values: [SQLValue] = []
            if let status { tests.append("status = ?"); values.append(.text(status.rawValue)) }
            if let ruleID { tests.append("rule_id = ?"); values.append(.text(ruleID.uuidString)) }
            if !search.isEmpty {
                tests.append("(instr(lower(original_path), lower(?)) OR instr(lower(COALESCE(result_path, '')), lower(?)))")
                values += [.text(search), .text(search)]
            }
            values.append(.integer(Int64(limit)))
            return try db.query("SELECT \(Self.activityColumns) FROM activity WHERE \(tests.joined(separator: " AND ")) ORDER BY date DESC, rowid DESC LIMIT ?",
                                values, Self.entry)
        }
    }

    func activity(id: UUID) throws -> ActivityEntry? {
        try sync {
            try db.query("SELECT \(Self.activityColumns) FROM activity WHERE id = ?", [.text(id.uuidString)], Self.entry).first
        }
    }

    /// The steps of one run on one file, oldest first.
    func activity(runID: UUID) throws -> [ActivityEntry] {
        try sync {
            try db.query("SELECT \(Self.activityColumns) FROM activity WHERE run_id = ? ORDER BY rowid", [.text(runID.uuidString)], Self.entry)
        }
    }

    func markUndone(_ id: UUID) throws {
        try sync { try db.run("UPDATE activity SET undone = 1 WHERE id = ?", [.text(id.uuidString)]) }
    }

    func deleteActivity(_ id: UUID) throws {
        try sync { try db.run("DELETE FROM activity WHERE id = ?", [.text(id.uuidString)]) }
    }

    public func clearActivity() throws { try sync { try db.run("DELETE FROM activity") } }

    private static func entry(_ row: Database.Row) -> ActivityEntry {
        ActivityEntry(
            id: row.uuid(0) ?? UUID(), runID: row.uuid(1) ?? UUID(), date: row.date(2), ruleID: row.uuid(3) ?? UUID(),
            ruleName: row.text(4) ?? "", action: row.text(5).flatMap(ActionType.init) ?? .move, step: Int(row.integer(12)),
            status: row.text(6).flatMap(ActivityStatus.init) ?? .failed, originalPath: row.text(7) ?? "",
            resultPath: row.text(8), message: row.text(9) ?? "",
            operation: row.data(10).flatMap { try? JSONDecoder().decode(OperationRecord.self, from: $0) }, isUndone: row.bool(11)
        )
    }

    // MARK: Logs

    public func log(_ level: LogLevel, _ message: String, context: String = "", date: Date = Date()) {
        sync {
            try? db.run("INSERT INTO logs (date, level, message, context) VALUES (?, ?, ?, ?)",
                        [.date(date), .text(level.rawValue), .text(message), .text(context)])
        }
    }

    /// Newest first.
    public func logs(limit: Int = 500) throws -> [LogEntry] {
        try sync {
            try db.query("SELECT id, date, level, message, context FROM logs ORDER BY id DESC LIMIT ?", [.integer(Int64(limit))]) {
                LogEntry(id: $0.integer(0), date: $0.date(1), level: $0.text(2).flatMap(LogLevel.init) ?? .info,
                         message: $0.text(3) ?? "", context: $0.text(4) ?? "")
            }
        }
    }

    public func clearLogs() throws { try sync { try db.run("DELETE FROM logs") } }

    /// Drops activity and logs that are older than the retention setting.
    public func prune(now: Date = Date()) throws {
        try sync {
            let limit = SQLValue.date(now.addingTimeInterval(-Double(preferences.retentionDays) * 86_400))
            try db.run("DELETE FROM activity WHERE date < ?", [limit])
            try db.run("DELETE FROM logs WHERE date < ?", [limit])
        }
    }
}
