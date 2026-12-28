#if os(macOS)
import Foundation
import Testing
@testable import FileMateCore

/// Uses the real Trash, tags, archiver and folder events. Everything else runs with stand-ins.
@Suite(.serialized) struct MacIntegrationTests {
    @Test func tagsThroughTheSystem() throws {
        let box = try Sandbox(platform: MacPlatform())
        let file = try box.write("Inbox/a.txt")
        try box.platform.setTags(["Red", "Project"], at: file)
        #expect(box.platform.tags(at: file) == ["Red", "Project"])
        #expect(try URL(filePath: file).resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Red", "Project"])
        try box.platform.setTags([], at: file)
        #expect(box.platform.tags(at: file) == [])
    }

    @Test func trashAndRestore() throws {
        let box = try Sandbox(platform: MacPlatform())
        let file = try box.write("Inbox/filemate-test-\(UUID().uuidString).txt", "keep")
        guard case .performed(let record) = try ActionExecutor(platform: box.platform).perform(RuleAction(.trash), on: file, now: Date()) else {
            Issue.record("Nothing happened"); return
        }
        #expect(!FileManager.default.fileExists(atPath: file) && record.resultPath.contains(".Trash"))
        _ = try UndoService(platform: box.platform).undo(record)
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "keep")
    }

    @Test func compressesWithDitto() throws {
        let box = try Sandbox(platform: MacPlatform())
        try box.write("Inbox/Folder ü/a.txt", "hello")
        guard case .performed(let record) = try ActionExecutor(platform: box.platform).perform(RuleAction(.compress), on: box.path("Inbox/Folder ü"), now: Date()) else {
            Issue.record("Nothing happened"); return
        }
        try Subprocess.run("/usr/bin/ditto", ["-x", "-k", record.resultPath, box.path("Unpacked")])
        #expect(box.text("Unpacked/Folder ü/a.txt") == "hello")
    }

    @Test func renamesWithExclusiveSystemCall() throws {
        let box = try Sandbox(platform: MacPlatform())
        let a = try box.write("Inbox/a.PDF", "a"), b = try box.write("Inbox/b.pdf", "b")
        #expect(throws: FileMateError.self) { try SafeFileOperations.renameExclusively(a, to: b) }
        #expect(box.text("Inbox/b.pdf") == "b")
        try SafeFileOperations.renameExclusively(a, to: box.path("Inbox/a.pdf"))
        #expect(box.names("Inbox") == ["a.pdf", "b.pdf"])
    }

    @Test func movesToAnotherVolume() throws {
        let box = try Sandbox(platform: MacPlatform())
        let image = box.path("disk.dmg"), mount = box.path("Mount")
        try Subprocess.run("/usr/bin/hdiutil", ["create", "-size", "10m", "-fs", "APFS", "-volname", "FMTest", image])
        try Subprocess.run("/usr/bin/hdiutil", ["attach", image, "-mountpoint", mount, "-nobrowse"])
        defer { try? Subprocess.run("/usr/bin/hdiutil", ["detach", mount, "-force"]) }
        let file = try box.write("Inbox/a.txt", "data")
        try box.platform.setTags(["Blue"], at: file)
        guard case .performed(let record) = try ActionExecutor(platform: box.platform).perform(RuleAction(.move, destination: mount), on: file, now: Date()) else {
            Issue.record("Nothing happened"); return
        }
        #expect(!FileManager.default.fileExists(atPath: file) && box.text("Mount/a.txt") == "data")
        #expect(box.platform.tags(at: record.resultPath) == ["Blue"])
        _ = try UndoService(platform: box.platform).undo(record)
        #expect(box.text("Inbox/a.txt") == "data")
    }

    @Test func realFolderEventsTriggerRules() async throws {
        let box = try Sandbox(platform: MacPlatform())
        try box.store.save(Rule(folderID: box.folder.id, name: "Live", runsOnModified: true, conditions: [.ext("pdf")],
                                actions: [RuleAction(.addTags, tags: ["Seen"]), RuleAction(.move, destination: box.path("Out"))]))
        let engine = AutomationEngine(store: box.store, platform: MacPlatform(), watcher: FSEventsWatcher())
        await engine.start()
        try await Task.sleep(for: .seconds(1))
        for index in 0..<20 { try box.write("Inbox/\(index).pdf") }
        for _ in 0..<60 where box.names("Out").count < 20 { try await Task.sleep(for: .milliseconds(500)) }
        await engine.stop()
        #expect(box.names("Out").count == 20)
        #expect(MacPlatform().tags(at: box.path("Out/3.pdf")) == ["Seen"])
        #expect(try box.store.activity().count == 40)
        #expect(MacPlatform().dateAdded(of: box.path("Out/3.pdf")) != nil)
    }
}
#endif
