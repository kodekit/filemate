import Foundation
@testable import FileMateCore

/// Uses plain folders and the `zip` tool, so tests never touch the real Trash.
struct TestPlatform: PlatformServices {
    let trash: String
    var added: [String: Date] = [:]

    func moveToTrash(_ path: String) throws -> String {
        let target = PathTools.join(trash, "\(UUID().uuidString)-\(PathTools.name(of: path))")
        try FileManager.default.moveItem(atPath: path, toPath: target)
        return target
    }
    func compress(_ path: String, to archivePath: String) throws {
        // `zip` adds ".zip" to names without an extension, hence the rename.
        try Subprocess.run("/usr/bin/zip", ["-q", "-r", archivePath + ".zip", "./" + PathTools.name(of: path)], in: PathTools.parent(of: path))
        try FileManager.default.moveItem(atPath: archivePath + ".zip", toPath: archivePath)
    }
    func dateAdded(of path: String) -> Date? { added[PathTools.name(of: path)] }
    func setTags(_ tags: [String], at path: String) throws {
        try ExtendedAttributes.setStrings(tags, for: ExtendedAttributes.tags, at: path)
    }
}

/// Collects the callback so that a test decides when a change is reported.
final class ManualWatcher: FolderWatching, @unchecked Sendable {
    private(set) var paths: [String] = []
    func watch(_ paths: [String], onChange: @escaping @Sendable (FolderChange) -> Void) { self.paths = paths }
    func stop() { paths = [] }
}

final class TestClock: @unchecked Sendable {
    var date = Date()
    func advance(_ seconds: TimeInterval) { date += seconds }
}

/// A temporary home with a database, an engine and helpers for files.
final class Sandbox {
    let base: String
    let inbox: String
    let store: Store
    let clock = TestClock()
    let platform: any PlatformServices
    let watcher = ManualWatcher()
    let engine: AutomationEngine
    let folder: WatchedFolder

    init(platform custom: (any PlatformServices)? = nil) throws {
        let root = PathTools.canonical(NSTemporaryDirectory())
        base = PathTools.join(root, "filemate-tests-\(UUID().uuidString)")
        inbox = PathTools.join(base, "Inbox")
        let trash = PathTools.join(base, "Trash")
        for path in [inbox, trash] { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        store = try Store(directory: PathTools.join(base, "Data"))
        platform = custom ?? TestPlatform(trash: trash)
        let clock = clock
        engine = AutomationEngine(store: store, platform: platform, watcher: watcher, now: { clock.date })
        folder = WatchedFolder(path: inbox)
        try store.save(folder)
        store.preferences.settleSeconds = 2
    }

    deinit { try? FileManager.default.removeItem(atPath: base) }

    func path(_ relative: String) -> String { PathTools.join(base, relative) }
    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: path(relative)) }
    func text(_ relative: String) -> String? { try? String(contentsOfFile: path(relative), encoding: .utf8) }
    func names(_ relative: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path(relative))) ?? []).sorted()
    }

    @discardableResult
    func write(_ relative: String, _ text: String = "content", modified: Date? = nil) throws -> String {
        let target = path(relative)
        try FileManager.default.createDirectory(atPath: PathTools.parent(of: target), withIntermediateDirectories: true)
        try text.write(toFile: target, atomically: false, encoding: .utf8)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target) }
        return target
    }

    func addRule(_ rule: Rule) async throws -> Rule {
        var rule = rule
        if rule.folderID == nil { rule.folderID = folder.id }
        if rule.name.isEmpty { rule.name = "Test" }
        try store.save(rule)
        await engine.reload()
        return rule
    }

    /// Lets the engine notice changes, wait until files are stable, and process them.
    func settle(rounds: Int = 2) async {
        await engine.environmentChanged()
        for _ in 0..<rounds {
            clock.advance(3)
            await engine.tick()
        }
    }

    func activity() throws -> [ActivityEntry] { try store.activity() }
}

extension Condition {
    static func ext(_ text: String) -> Condition { Condition(.fileExtension, .equals, text: text) }
    static let isFile = Condition(.itemType)
}
