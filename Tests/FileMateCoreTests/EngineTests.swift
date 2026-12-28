import Foundation
import Testing
@testable import FileMateCore

@Suite struct EngineTests {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    func mover(_ to: String = "Out", _ conditions: [Condition] = [.ext("pdf")]) -> Rule {
        Rule(conditions: conditions, actions: [RuleAction(.move, destination: box.path(to))])
    }

    @Test func movesNewFilesAndLeavesExistingOnes() async throws {
        try box.write("Inbox/before.pdf")
        await box.engine.start()
        _ = try await box.addRule(mover())
        try box.write("Inbox/after.pdf", "hello")
        try box.write("Inbox/note.txt")
        await box.settle()
        #expect(box.names("Inbox") == ["before.pdf", "note.txt"])
        #expect(box.text("Out/after.pdf") == "hello")
        let entry = try #require(try box.activity().first)
        #expect(entry.status == .successful && entry.resultPath == box.path("Out/after.pdf") && entry.ruleName == "Test")
        #expect(try box.activity().count == 1)
    }

    @Test func waitsUntilFilesAreComplete() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover())
        let file = try box.write("Inbox/big.pdf", "1")
        await box.engine.environmentChanged()
        for text in ["12", "123", "1234"] {
            box.clock.advance(3)
            try text.write(toFile: file, atomically: false, encoding: .utf8)
            await box.engine.tick()
            #expect(box.exists("Inbox/big.pdf"))
        }
        await box.settle()
        #expect(box.text("Out/big.pdf") == "1234")
    }

    @Test func ignoresPartialDownloads() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover("Out", [.isFile]))
        try box.write("Inbox/a.pdf.crdownload")
        try box.write("Inbox/b.pdf", "")
        try box.write("Inbox/b.pdf.part")
        try box.write("Inbox/.hidden")
        try box.write("Inbox/~$doc.docx")
        await box.settle()
        #expect(box.names("Out").isEmpty)
        try FileManager.default.moveItem(atPath: box.path("Inbox/a.pdf.crdownload"), toPath: box.path("Inbox/a.pdf"))
        try FileManager.default.removeItem(atPath: box.path("Inbox/b.pdf"))
        try FileManager.default.moveItem(atPath: box.path("Inbox/b.pdf.part"), toPath: box.path("Inbox/b.pdf"))
        await box.settle(rounds: 3)
        #expect(box.names("Out") == ["a.pdf", "b.pdf"])
    }

    @Test func findsFilesAddedWhileClosed() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover())
        await box.engine.stop()
        try box.write("Inbox/later.pdf")
        let clock = box.clock
        let second = AutomationEngine(store: box.store, platform: box.platform, watcher: ManualWatcher(), now: { clock.date })
        await second.start()
        box.clock.advance(3)
        await second.tick()
        #expect(box.exists("Out/later.pdf"))
    }

    @Test func modifiedTrigger() async throws {
        let file = try box.write("Inbox/a.txt", "1")
        await box.engine.start()
        var rule = Rule(runsOnAdded: false, runsOnModified: true, conditions: [.ext("txt")], actions: [RuleAction(.addTags, tags: ["Changed"])])
        rule = try await box.addRule(rule)
        try box.write("Inbox/new.txt")
        await box.settle()
        #expect(try box.activity().isEmpty)
        try "22".write(toFile: file, atomically: false, encoding: .utf8)
        await box.settle()
        #expect(try box.activity().map(\.fileName) == ["a.txt"])
        // The tag that the rule added must not count as a change.
        await box.settle()
        #expect(try box.activity().count == 1)
        // A tag that the user adds does.
        try box.platform.setTags(["Mine"], at: file)
        await box.settle()
        #expect(try box.activity().count == 2)
        #expect(box.platform.tags(at: file) == ["Mine", "Changed"])
    }

    @Test func renameInPlaceRunsOnce() async throws {
        await box.engine.start()
        var rule = Rule(runsOnModified: true, conditions: [.isFile], actions: [RuleAction(.rename, pattern: "x {name}")])
        rule.schedule = .quarterHour
        _ = try await box.addRule(rule)
        try box.write("Inbox/a.txt")
        await box.settle(rounds: 4)
        #expect(box.names("Inbox") == ["x a.txt"])
        box.clock.advance(3600)
        await box.settle(rounds: 4)
        #expect(box.names("Inbox") == ["x a.txt"])
    }

    @Test func rulesRunInOrderAndPassTheFileOn() async throws {
        await box.engine.start()
        _ = try await box.addRule(Rule(name: "1", conditions: [.ext("pdf")], actions: [RuleAction(.rename, pattern: "Invoice {name}")]))
        _ = try await box.addRule(Rule(name: "2", conditions: [Condition(.name, .startsWith, text: "Invoice")],
                                       actions: [RuleAction(.addTags, tags: ["Money"]), RuleAction(.move, destination: box.path("Out"))]))
        _ = try await box.addRule(Rule(name: "3", conditions: [.isFile], actions: [RuleAction(.trash)]))
        try box.write("Inbox/a.pdf")
        await box.settle()
        #expect(box.names("Out") == ["Invoice a.pdf"])
        #expect(box.platform.tags(at: box.path("Out/Invoice a.pdf")) == ["Money"])
        #expect(box.names("Trash").isEmpty)
    }

    @Test func twoFoldersCannotLoop() async throws {
        let other = WatchedFolder(path: box.path("Other"))
        try FileManager.default.createDirectory(atPath: other.path, withIntermediateDirectories: true)
        try box.store.save(other)
        await box.engine.start()
        _ = try await box.addRule(mover("Other"))
        _ = try await box.addRule(Rule(folderID: other.id, name: "Back", conditions: [.ext("pdf")], actions: [RuleAction(.move, destination: box.inbox)]))
        try box.write("Inbox/a.pdf")
        await box.settle(rounds: 6)
        #expect(try box.activity().count == 2)
        #expect(box.names("Inbox") == ["a.pdf"])
        await box.settle(rounds: 3)
        #expect(try box.activity().count == 2)
    }

    @Test func ownFoldersAreNotProcessed() async throws {
        await box.engine.start()
        let rule = try await box.addRule(Rule(schedule: .quarterHour, conditions: [Condition(.name, .doesNotContain, text: "zzz")],
                                              actions: [RuleAction(.move, destination: box.inbox, subfolder: "{type}")]))
        try box.write("Inbox/a.pdf")
        try box.write("Inbox/Project/x.txt")
        await box.settle()
        #expect(box.names("Inbox") == ["Documents", "Folders"])
        #expect(box.exists("Inbox/Folders/Project/x.txt"))
        box.clock.advance(3600)
        await box.settle(rounds: 3)
        let report = try await box.engine.dryRun(rule)
        #expect(report.checkedCount == 0)
        #expect(box.names("Inbox") == ["Documents", "Folders"])
    }

    @Test func subfolders() async throws {
        try box.write("Inbox/sub/old.pdf")
        await box.engine.start()
        var rule = try await box.addRule(mover())
        try box.write("Inbox/sub/shallow.pdf")
        await box.settle()
        #expect(!box.exists("Out/shallow.pdf"))
        rule.includesSubfolders = true
        rule = try await box.addRule(rule)
        // Turning the option on must not sweep up what is already there.
        await box.settle()
        #expect(box.names("Inbox/sub") == ["old.pdf", "shallow.pdf"])
        try box.write("Inbox/sub/deeper/new.pdf")
        try box.write("Inbox/sub/Tool.app/inside.pdf")
        await box.settle()
        #expect(box.names("Out") == ["new.pdf"])
    }

    @Test func scheduleHandlesAgeingFiles() async throws {
        await box.engine.start()
        try box.write("Inbox/a.log", modified: box.clock.date.addingTimeInterval(-29.5 * 86_400))
        _ = try await box.addRule(Rule(runsOnAdded: false, schedule: .day, conditions: [Condition(.dateModified, .olderThan, amount: 30, timeUnit: .days)], actions: [RuleAction(.trash)]))
        await box.settle()
        #expect(box.exists("Inbox/a.log"))
        box.clock.advance(86_400)
        await box.engine.tick()
        #expect(!box.exists("Inbox/a.log"))
        #expect(box.names("Trash").count == 1)
    }

    @Test func scheduledCopyDoesNotPileUp() async throws {
        await box.engine.start()
        try box.write("Inbox/a.txt", modified: box.clock.date.addingTimeInterval(-100))
        _ = try await box.addRule(Rule(runsOnAdded: false, schedule: .hour, conditions: [.isFile], actions: [RuleAction(.copy, destination: box.path("Out"))]))
        for _ in 0..<4 { box.clock.advance(3700); await box.engine.tick() }
        #expect(box.names("Out") == ["a.txt"])
    }

    @Test func pauseAndResume() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover())
        await box.engine.setPaused(true)
        try box.write("Inbox/a.pdf")
        await box.settle()
        #expect(box.exists("Inbox/a.pdf"))
        await box.engine.setPaused(false)
        await box.settle()
        #expect(box.exists("Out/a.pdf"))
    }

    @Test func disabledRuleNeverCatchesUp() async throws {
        await box.engine.start()
        var rule = mover()
        rule.isEnabled = false
        rule = try await box.addRule(rule)
        try box.write("Inbox/a.pdf")
        await box.settle()
        rule.isEnabled = true
        _ = try await box.addRule(rule)
        await box.settle()
        #expect(box.exists("Inbox/a.pdf"))
    }

    @Test func missingFolderKeepsItsRecord() async throws {
        try box.write("Inbox/old.pdf")
        await box.engine.start()
        _ = try await box.addRule(mover())
        try FileManager.default.moveItem(atPath: box.inbox, toPath: box.path("Away"))
        await box.settle()
        try FileManager.default.moveItem(atPath: box.path("Away"), toPath: box.inbox)
        try box.write("Inbox/new.pdf")
        await box.settle()
        #expect(box.names("Inbox") == ["old.pdf"])
        #expect(box.names("Out") == ["new.pdf"])
        // A different folder at the same path, as with an empty mount point, starts fresh.
        try FileManager.default.moveItem(atPath: box.inbox, toPath: box.path("Away"))
        try box.write("Inbox/other.pdf")
        await box.settle()
        #expect(box.names("Inbox") == ["other.pdf"])
    }

    @Test func retriesWhenTheDestinationIsBack() async throws {
        await box.engine.start()
        var rule = mover()
        rule.actions[0].createsMissingFolders = false
        _ = try await box.addRule(rule)
        try box.write("Inbox/a.pdf")
        await box.settle()
        #expect(try box.activity().first?.status == .failed)
        #expect(try !box.store.logs().isEmpty)
        try FileManager.default.createDirectory(atPath: box.path("Out"), withIntermediateDirectories: true)
        await box.settle()
        #expect(box.exists("Out/a.pdf"))
    }

    @Test func retryContinuesAtTheFailedStep() async throws {
        await box.engine.start()
        _ = try await box.addRule(Rule(conditions: [.ext("pdf")], actions: [
            RuleAction(.rename, pattern: "x {name}"), RuleAction(.move, destination: box.path("Out"), createsMissingFolders: false)]))
        try box.write("Inbox/a.pdf")
        await box.settle()
        #expect(box.names("Inbox") == ["x a.pdf"])
        let failed = try #require(try box.activity().first { $0.status == .failed })
        try FileManager.default.createDirectory(atPath: box.path("Out"), withIntermediateDirectories: true)
        try await box.engine.retry(failed.id)
        #expect(box.names("Out") == ["x a.pdf"])
    }

    @Test func oneFailureDoesNotStopOthers() async throws {
        await box.engine.start()
        try box.write("Out/Documents")
        _ = try await box.addRule(Rule(conditions: [.isFile], actions: [RuleAction(.move, destination: box.path("Out"), subfolder: "{type}")]))
        try box.write("Inbox/a.pdf")
        try box.write("Inbox/b.png")
        await box.settle()
        #expect(box.exists("Inbox/a.pdf") && box.exists("Out/Images/b.png"))
        #expect(try box.activity().map(\.status).sorted { $0.rawValue < $1.rawValue } == [.failed, .successful])
    }

    @Test func runNowUsesExistingFilesOnce() async throws {
        for name in ["a", "b", "c"] { try box.write("Inbox/\(name).pdf") }
        await box.engine.start()
        var rule = Rule(isEnabled: false, conditions: [.ext("pdf")], actions: [RuleAction(.copy, destination: box.path("Out")), RuleAction(.rename, pattern: "done {name}")])
        rule = try await box.addRule(rule)
        let summary = try await box.engine.runNow(rule)
        #expect(summary.completed == 3 && summary.failed == 0)
        #expect(box.names("Inbox") == ["done a.pdf", "done b.pdf", "done c.pdf"])
        #expect(box.names("Out") == ["a.pdf", "b.pdf", "c.pdf"])
    }

    @Test func symbolicLinksAreLeftAlone() async throws {
        await box.engine.start()
        try box.write("Secret/key.pdf")
        _ = try await box.addRule(mover("Out", [Condition(.name, .contains, text: "e")]))
        try FileManager.default.createSymbolicLink(atPath: box.path("Inbox/evil"), withDestinationPath: box.path("Secret"))
        await box.settle()
        #expect(box.names("Inbox") == ["evil"] && box.exists("Secret/key.pdf"))
    }

    @Test func dryRunMatchesTheRealRun() async throws {
        try box.write("Inbox/a.pdf"); try box.write("Inbox/b.txt"); try box.write("Out/a.pdf", "old")
        try box.write("Inbox/A copy.pdf")
        await box.engine.start()
        let rule = try await box.addRule(Rule(conditions: [.ext("pdf")], actions: [
            RuleAction(.rename, pattern: "same"), RuleAction(.move, destination: box.path("Out"))]))
        let before = box.names("Inbox")
        let report = try await box.engine.dryRun(rule)
        #expect(box.names("Inbox") == before && box.names("Out") == ["a.pdf"])
        #expect(report.matchCount == 2 && report.checkedCount == 3)
        #expect(report.files.last?.conditions.first?.passed == false)
        _ = try await box.engine.runNow(rule)
        let planned = Set(report.files.filter(\.matches).compactMap { $0.steps.last?.text.replacingOccurrences(of: "Move to ", with: "") }.map(PathTools.name))
        #expect(planned == Set(box.names("Out")).subtracting(["a.pdf"]))
    }

    @Test func prunesOldActivity() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover())
        try box.write("Inbox/a.pdf")
        await box.settle()
        #expect(try box.activity().count == 1)
        box.clock.advance(31 * 86_400)
        await box.engine.tick()
        #expect(try box.activity().isEmpty)
    }

    @Test func deletingAFolderKeepsItsRules() async throws {
        let rule = try await box.addRule(mover())
        try box.store.deleteFolder(box.folder.id)
        let saved = try #require(try box.store.rules().first)
        #expect(saved.id == rule.id && saved.folderID == nil && !saved.isEnabled)
    }

    @Test func handlesManyFiles() async throws {
        await box.engine.start()
        _ = try await box.addRule(mover())
        for index in 0..<2000 { _ = FileManager.default.createFile(atPath: box.path("Inbox/\(index).pdf"), contents: Data("x".utf8)) }
        let start = Date()
        await box.settle()
        let seconds = Date().timeIntervalSince(start)
        #expect(box.names("Out").count == 2000)
        #expect(seconds < 20)
        print("2000 files in \(seconds) s")
    }
}
