import Foundation
import FileMateCore
import Testing
@testable import FileMate

/// Drives the model the way the window does.
@MainActor
@Suite struct AppModelTests {
    let base = PathTools.canonical(NSTemporaryDirectory()) + "/filemate-app-tests-\(UUID().uuidString)"
    let model: AppModel

    init() throws {
        for name in ["In", "Out"] {
            try FileManager.default.createDirectory(atPath: "\(base)/\(name)", withIntermediateDirectories: true)
        }
        model = AppModel(store: try Store(directory: base + "/Data"))
        model.addFolder(base + "/In")
    }

    /// Fills in the new rule that `addRule` prepared, and saves it.
    func saveRule(_ name: String) {
        model.addRule()
        model.draft?.name = name
        model.draft?.conditions = [Condition(.fileExtension, text: "pdf")]
        model.draft?.actions = [RuleAction(.move, destination: base + "/Out"), RuleAction(.addTags, tags: [" Work ", ""])]
        model.draft?.isEnabled = true
        model.requestSave()
    }

    @Test func createsAndSavesRules() {
        model.addRule()
        #expect(model.isDirty && model.rules.isEmpty)
        #expect(model.draft?.isEnabled == false, "A new rule must not act before the user turns it on")
        model.requestSave()
        #expect(model.message != nil && model.rules.isEmpty, "An incomplete rule must not be saved")
        model.revert()
        saveRule("A")
        #expect(model.rules.map(\.name) == ["A"] && !model.isDirty)
        #expect(model.rules[0].actions[1].tags == ["Work"] && model.rules[0].folderID == model.folders[0].id)
        #expect(model.selectedRuleID == model.rules[0].id)
    }

    @Test func protectsUnsavedChanges() {
        saveRule("A"); saveRule("B")
        model.draft?.name = "Changed"
        model.select(id: model.rules[0].id)
        #expect(model.pendingDiscard != nil && model.draft?.name == "Changed")
        model.discardAndContinue()
        #expect(model.draft?.name == "A" && model.rules.map(\.name) == ["A", "B"])
    }

    @Test func asksBeforeReplacing() {
        saveRule("A")
        model.draft?.actions[0].conflictPolicy = .replace
        model.requestSave()
        #expect(model.asksAboutReplacing && model.isDirty)
        model.save()
        #expect(!model.isDirty)
    }

    @Test func editorSwitchWorksAtOnce() {
        saveRule("A")
        model.draft?.name = "Changed"
        model.setDraftEnabled(false)
        #expect(model.rules[0].isEnabled == false && model.rules[0].name == "A" && model.isDirty)
        model.setDraftEnabled(true)
        #expect(model.rules[0].isEnabled && model.rules[0].name == "Changed" && !model.isDirty, "The rule on the screen is the one that runs")
    }

    @Test func managesRules() {
        saveRule("A"); saveRule("B"); saveRule("C")
        model.moveRules(from: [2], to: 0)
        #expect(model.rules.map(\.name) == ["C", "A", "B"])
        model.moveRules(from: [0], to: 3)
        #expect(model.rules.map(\.name) == ["A", "B", "C"])
        model.setEnabled(false, model.rules[1])
        #expect(!model.rules[1].isEnabled)
        model.duplicate(model.rules[0])
        #expect(model.rules.last?.name == "A copy" && model.rules.last?.isEnabled == false && !model.isDirty)
        model.delete(model.rules[0])
        #expect(model.rules.map(\.name) == ["B", "C", "A copy"])
    }

    @Test func managesFolders() {
        saveRule("A")
        #expect(!model.addFolder(base + "/In"), "A folder can only be added once")
        #expect(!model.addFolder("/System"))
        model.message = nil
        model.go(to: .folder(model.folders[0].id))
        #expect(model.visibleRules.count == 1)
        model.remove(model.folders[0])
        #expect(model.folders.isEmpty && model.selection == .rules && model.rules[0].folderID == nil && !model.rules[0].isEnabled)
        model.setEnabled(true, model.rules[0])
        #expect(model.message != nil && !model.rules[0].isEnabled, "A rule without a folder must stay off")
    }

    @Test func navigates() {
        model.go(to: .activity); model.go(to: .settings)
        model.goBack()
        #expect(model.selection == .activity && model.canGoForward)
        model.goForward()
        #expect(model.selection == .settings)
        model.addRule(.sortDownloads)
        #expect(model.selection == .rules && model.draft?.isEnabled == false)
    }

    @Test func processesAndUndoes() async throws {
        saveRule("A")
        model.start()
        try await Task.sleep(for: .seconds(1))
        try "x".write(toFile: base + "/In/a.pdf", atomically: false, encoding: .utf8)
        for _ in 0..<40 where model.activity.count < 2 { try await Task.sleep(for: .milliseconds(500)) }
        #expect(model.activity.map(\.action) == [.addTags, .move])
        #expect(model.recentlyHandled(by: model.rules[0].id).map(\.fileName) == ["a.pdf"])
        model.undoRun(try #require(model.activity.first))
        for _ in 0..<20 where !model.activity.allSatisfy(\.isUndone) { try await Task.sleep(for: .milliseconds(250)) }
        #expect(FileManager.default.fileExists(atPath: base + "/In/a.pdf"))
        try await Task.sleep(for: .seconds(5))
        #expect(FileManager.default.fileExists(atPath: base + "/In/a.pdf"), "An undone file must not be moved again")
        await model.engine.stop()
        try? FileManager.default.removeItem(atPath: base)
    }
}
