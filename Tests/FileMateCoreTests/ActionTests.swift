import Foundation
import Testing
@testable import FileMateCore

@Suite struct ActionTests {
    let box: Sandbox
    let executor: ActionExecutor
    let undo: UndoService
    init() throws {
        box = try Sandbox()
        executor = ActionExecutor(platform: box.platform)
        undo = UndoService(platform: box.platform)
    }

    func record(_ action: RuleAction, _ path: String) throws -> OperationRecord {
        guard case .performed(let record) = try executor.perform(action, on: path, now: Date()) else {
            throw FileMateError(.invalid, "The step changed nothing.")
        }
        return record
    }

    @Test func neverOverwritesByDefault() throws {
        try box.write("Out/a.txt", "old")
        let result = try record(RuleAction(.move, destination: box.path("Out")), try box.write("Inbox/a.txt", "new"))
        #expect(box.text("Out/a.txt") == "old" && box.text("Out/a 2.txt") == "new")
        _ = try undo.undo(result)
        #expect(box.text("Inbox/a.txt") == "new" && box.names("Out") == ["a.txt"])
    }

    @Test func skipLeavesEverything() throws {
        try box.write("Out/a.txt", "old")
        let file = try box.write("Inbox/a.txt", "new")
        for type in [ActionType.move, .copy] {
            guard case .skipped = try executor.perform(RuleAction(type, destination: box.path("Out"), conflictPolicy: .skip), on: file, now: Date()) else {
                Issue.record("Expected a skip"); return
            }
        }
        #expect(box.text("Out/a.txt") == "old" && box.text("Inbox/a.txt") == "new" && box.names("Out") == ["a.txt"])
    }

    @Test func replaceKeepsTheOldFileInTheTrash() throws {
        try box.write("Out/a.txt", "old")
        let file = try box.write("Inbox/a.txt", "new")
        let result = try record(RuleAction(.move, destination: box.path("Out"), conflictPolicy: .replace), file)
        #expect(box.text("Out/a.txt") == "new" && box.names("Trash").count == 1)
        _ = try undo.undo(result)
        #expect(box.text("Out/a.txt") == "old" && box.text("Inbox/a.txt") == "new" && box.names("Trash").isEmpty)
    }

    @Test func replaceCannotTrashTheFileItself() throws {
        let file = try box.write("Inbox/a.txt")
        #expect(throws: FileMateError.self) {
            try executor.perform(RuleAction(.copy, destination: box.inbox, conflictPolicy: .replace), on: file, now: Date())
        }
        #expect(box.exists("Inbox/a.txt") && box.names("Trash").isEmpty)
    }

    @Test func copyAndUndo() throws {
        let file = try box.write("Inbox/a.txt")
        let result = try record(RuleAction(.copy, destination: box.path("Out"), subfolder: "x/y"), file)
        #expect(box.exists("Out/x/y/a.txt") && box.exists("Inbox/a.txt"))
        try "edited".write(toFile: result.resultPath, atomically: false, encoding: .utf8)
        #expect(throws: FileMateError.self) { try undo.undo(result) }
        #expect(box.text("Out/x/y/a.txt") == "edited")
        let second = try record(RuleAction(.copy, destination: box.path("Out2")), file)
        _ = try undo.undo(second)
        #expect(box.names("Out2").isEmpty)
        let third = try record(RuleAction(.copy, destination: box.path("Out3")), file)
        try FileManager.default.removeItem(atPath: file)
        #expect(throws: FileMateError.self) { try undo.undo(third) }
        #expect(box.exists("Out3/a.txt"))
    }

    @Test func renameAndUndo() throws {
        let file = try box.write("Inbox/a.txt")
        let result = try record(RuleAction(.rename, pattern: "b {name}"), file)
        #expect(box.names("Inbox") == ["b a.txt"])
        try box.write("Inbox/a.txt", "newcomer")
        #expect(throws: FileMateError.self) { try undo.undo(result) }
        #expect(box.text("Inbox/a.txt") == "newcomer")
        try FileManager.default.removeItem(atPath: file)
        _ = try undo.undo(result)
        #expect(box.names("Inbox") == ["a.txt"])
        guard case .unchanged = try executor.perform(RuleAction(.rename, pattern: "{name}"), on: file, now: Date()) else {
            Issue.record("Expected no change"); return
        }
    }

    @Test func tagsAndUndo() throws {
        let file = try box.write("Inbox/a.txt")
        try box.platform.setTags(["Red"], at: file)
        let added = try record(RuleAction(.addTags, tags: ["Work", "red"]), file)
        #expect(box.platform.tags(at: file) == ["Red", "Work"])
        let removed = try record(RuleAction(.removeTags, tags: ["RED"]), file)
        #expect(box.platform.tags(at: file) == ["Work"])
        #expect(throws: FileMateError.self) { try undo.undo(added) }
        _ = try undo.undo(removed)
        _ = try undo.undo(added)
        #expect(box.platform.tags(at: file) == ["Red"])
    }

    @Test func compressAndUndo() throws {
        try box.write("Inbox/Folder/a.txt")
        let kept = try record(RuleAction(.compress), box.path("Inbox/Folder"))
        #expect(box.names("Inbox") == ["Folder", "Folder.zip"])
        _ = try undo.undo(kept)
        #expect(box.names("Inbox") == ["Folder"])
        let replaced = try record(RuleAction(.compress, keepsOriginal: false), box.path("Inbox/Folder"))
        #expect(box.names("Inbox") == ["Folder.zip"])
        _ = try undo.undo(replaced)
        #expect(box.names("Inbox") == ["Folder"] && box.exists("Inbox/Folder/a.txt"))
        // Names that look like options or shell code are only names.
        for name in ["-rf.txt", "$(touch x);.txt", "a'b\"c.txt"] {
            _ = try record(RuleAction(.compress), try box.write("Inbox/" + name))
            #expect(box.exists("Inbox/\(name).zip"))
        }
    }

    @Test func trashAndUndo() throws {
        let result = try record(RuleAction(.trash), try box.write("Inbox/a.txt"))
        #expect(!box.exists("Inbox/a.txt"))
        _ = try undo.undo(result)
        #expect(box.exists("Inbox/a.txt"))
    }

    @Test func refusesImpossibleTargets() throws {
        let file = try box.write("Inbox/a.txt")
        for action in [
            RuleAction(.move, destination: "/Volumes/NotConnected-\(UUID())/x"),
            RuleAction(.move, destination: box.path("Missing"), createsMissingFolders: false),
            RuleAction(.move, destination: file),
        ] {
            #expect(throws: (any Error).self) { try executor.perform(action, on: file, now: Date()) }
        }
        try box.write("Inbox/Folder/x")
        #expect(throws: FileMateError.self) {
            try executor.perform(RuleAction(.move, destination: box.path("Inbox/Folder"), subfolder: "in"), on: box.path("Inbox/Folder"), now: Date())
        }
        #expect(box.names("Inbox") == ["Folder", "a.txt"])
    }

    @Test func noTemporaryFilesRemain() throws {
        let file = try box.write("Inbox/a.txt")
        try box.write("Out/a.txt")
        _ = try record(RuleAction(.copy, destination: box.path("Out")), file)
        _ = try record(RuleAction(.compress), file)
        #expect((box.names("Out") + box.names("Inbox")).allSatisfy { !$0.hasPrefix(".filemate") })
    }

    @Test func movesAcrossVolumes() throws {
        #if os(Linux)
        let file = try box.write("Inbox/Folder/a.txt", "data")
        let other = "/dev/shm/filemate-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: other) }
        guard let shm = try FileItem.read("/dev/shm"), shm.device != (try FileItem.require(file)).device else { return }
        let result = try record(RuleAction(.move, destination: other), box.path("Inbox/Folder"))
        #expect(box.names("Inbox").isEmpty)
        #expect(try String(contentsOfFile: other + "/Folder/a.txt", encoding: .utf8) == "data")
        _ = try undo.undo(result)
        #expect(box.text("Inbox/Folder/a.txt") == "data")
        #endif
    }
}
