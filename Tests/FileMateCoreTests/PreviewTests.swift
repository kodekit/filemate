import Foundation
import Testing
@testable import FileMateCore

/// Dry Run and Run Now next to a rule that is switched on. In 1.0 the rule moved the file before or
/// while the preview was open, and the preview then reported nothing.
@Suite struct PreviewTests {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    func videoRule() async throws -> Rule {
        try await box.addRule(Rule(conditions: [Condition(.kind, .equals, kind: .video)], actions: [RuleAction(.move, destination: box.path("Out"))]))
    }

    @Test func automationWaitsWhileAPreviewIsOpen() async throws {
        await box.engine.start()
        let rule = try await videoRule()
        let preview = UUID()
        try box.write("Inbox/clip.mp4")
        await box.engine.hold(box.folder.id, for: preview)
        await box.settle(rounds: 4)
        #expect(try await box.engine.dryRun(rule).matchCount == 1)
        #expect(box.exists("Inbox/clip.mp4"), "A dry run must not move anything")
        let summary = try await box.engine.runNow(rule)
        #expect(summary.completed == 1 && summary.steps.map(\.resultPath) == [box.path("Out/clip.mp4")])
        // Files that arrive meanwhile are handled after the preview is closed.
        try box.write("Inbox/second.mp4")
        await box.settle()
        #expect(box.exists("Inbox/second.mp4"))
        await box.engine.release(preview)
        await box.settle()
        #expect(box.names("Out") == ["clip.mp4", "second.mp4"])
    }

    @Test func schedulesWaitToo() async throws {
        await box.engine.start()
        try box.write("Inbox/a.txt", modified: box.clock.date.addingTimeInterval(-100))
        _ = try await box.addRule(Rule(runsOnAdded: false, schedule: .hour, conditions: [.isFile], actions: [RuleAction(.trash)]))
        let preview = UUID()
        await box.engine.hold(box.folder.id, for: preview)
        box.clock.advance(3700)
        await box.engine.tick()
        #expect(box.exists("Inbox/a.txt"))
        await box.engine.release(preview)
        await box.engine.tick()
        #expect(!box.exists("Inbox/a.txt"))
    }

    @Test func scheduleComesBackForFilesThatJustChanged() async throws {
        await box.engine.start()
        _ = try await box.addRule(Rule(runsOnAdded: false, schedule: .hour, conditions: [.isFile], actions: [RuleAction(.trash)]))
        box.clock.advance(3700)
        try box.write("Inbox/fresh.txt", modified: box.clock.date)
        await box.engine.tick()
        #expect(box.exists("Inbox/fresh.txt"), "It may still be written")
        box.clock.advance(11)
        await box.engine.tick()
        #expect(!box.exists("Inbox/fresh.txt"), "It must not wait for another hour")
    }

    @Test func understandsTheOldTypeToken() throws {
        #expect(try NamePattern("{kind}").folderNames(.sample) == ["Documents"])
        #expect(try NamePattern("{type}").folderNames(.sample) == ["Documents"])
    }

    @Test func detectsBlockedFolders() throws {
        try FileManager.default.createDirectory(atPath: box.path("Closed"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o000])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: box.path("Closed")) }
        // The root user, which some build machines use, can read everything.
        if getuid() != 0 { #expect(!PathTools.isReadable(box.path("Closed"))) }
        #expect(PathTools.isReadable(box.inbox) && PathTools.isReadable(box.path("Inbox/new/folder")))
    }
}
