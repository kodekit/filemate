import Foundation
import Testing
@testable import FileMateCore

private let environment = ProcessInfo.processInfo.environment
private func isPhase(_ name: String) -> Bool { environment["FILEMATE_ACCEPTANCE"] == name }

/// Runs every condition and action on a folder with many types of files, and compares the disk with
/// what FileMate reports. `runsInProcess` uses the engine directly. Scripts/acceptance-test.sh runs
/// the same cases through the finished app: prepare, start the app, drop, wait, verify, undo.
@Suite(.serialized) struct AcceptanceTests {
    private struct World {
        let base: String
        let store: Store
        let platform: any PlatformServices
        let cases: [AcceptanceCase]

        init(base: String, platform: any PlatformServices) throws {
            self.base = base
            self.platform = platform
            store = try Store(directory: base + "/Data")
            cases = AcceptanceCase.conditionCases + AcceptanceCase.actionCases(platform)
        }
        func watch(_ test: AcceptanceCase) -> String { "\(base)/Watch/\(test.name)" }
        func out(_ test: AcceptanceCase) -> String { "\(base)/Move/\(test.name)" }

        func prepare() throws {
            for test in cases {
                for folder in [watch(test), out(test)] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
                for name in test.existing { try "existing".write(toFile: "\(out(test))/\(name)", atomically: false, encoding: .utf8) }
                if test.startsWithFiles { try AcceptanceFiles.create(in: watch(test), platform: platform) }
                let folder = WatchedFolder(path: watch(test))
                try store.save(folder)
                var rule = test.rule(out(test))
                rule.name = test.name
                rule.folderID = folder.id
                #expect(RuleValidator.issues(in: rule, folders: [folder]).filter { $0.severity == .error } == [], "\(test.name)")
                try store.save(rule)
                if rule.schedule != nil { try store.setLastRun(Date(timeIntervalSinceNow: -7200), of: rule.id) }
            }
        }

        func drop() throws {
            for test in cases where !test.startsWithFiles { try AcceptanceFiles.create(in: watch(test), platform: platform) }
        }

        func content(_ folder: String) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []) }

        func verify() throws {
            let rules = try store.rules()
            for test in cases {
                let rule = try #require(rules.first { $0.name == test.name })
                let entries = try store.activity(ruleID: rule.id)
                let failures = entries.filter { $0.status == .failed }.map { "\($0.fileName): \($0.message)" }
                #expect(failures == [], "\(test.name)")
                if let check = test.check {
                    #expect(check(watch(test), out(test)) == [], "\(test.name)")
                } else {
                    #expect(content(out(test)) == test.expected, "\(test.name): destination")
                    #expect(content(watch(test)) == AcceptanceFiles.all.union(AcceptanceFiles.neverTouched).subtracting(test.expected), "\(test.name): watched folder")
                }
                #expect(content(watch(test)).isSuperset(of: AcceptanceFiles.neverTouched), "\(test.name): hidden or unfinished files were touched")
                // The first step of each run names the original file.
                let first = Dictionary(grouping: entries.filter { $0.status == .successful }, by: \.runID).compactMap { $0.value.min { $0.step < $1.step }?.fileName }
                #expect(first.count == test.expected.count && Set(first) == test.expected, "\(test.name): the app reports \(first)")
                for entry in entries where entry.status == .successful && entry.action != .trash {
                    let last = entries.filter { $0.runID == entry.runID && $0.status == .successful }.max { $0.step < $1.step }
                    if entry.id == last?.id { #expect(FileManager.default.fileExists(atPath: entry.resultPath ?? ""), "\(test.name): \(entry.resultPath ?? "") is reported but missing") }
                }
            }
        }

        /// Undoes everything and checks that each watched folder looks as it did at first.
        func undoAll() async throws {
            let engine = AutomationEngine(store: store, platform: platform, watcher: ManualWatcher())
            for run in Set(try store.activity(status: .successful, limit: 100_000).map(\.runID)) { try await engine.undoRun(run) }
            for test in cases {
                #expect(content(watch(test)) == AcceptanceFiles.all.union(AcceptanceFiles.neverTouched), "\(test.name): after undo")
                #expect(Set(platform.tags(at: watch(test) + "/report.pdf")) == ["Work", "Keep"], "\(test.name): tags after undo")
                for name in test.existing {
                    #expect(try String(contentsOfFile: "\(out(test))/\(name)", encoding: .utf8) == "existing", "\(test.name): replaced file after undo")
                }
            }
        }
    }

    @Test func runsInProcess() async throws {
        let box = try Sandbox()
        let platform = AddedNow(base: box.platform)
        let world = try World(base: box.path("World"), platform: platform)
        try world.prepare()
        world.store.preferences.settleSeconds = 0
        let clock = TestClock()
        let engine = AutomationEngine(store: world.store, platform: platform, watcher: ManualWatcher(), now: { clock.date })
        await engine.start()
        try world.drop()
        clock.advance(5)
        // Dry Run has to name exactly the expected files and must not change anything.
        for test in world.cases where !test.startsWithFiles {
            let rule = try #require(try world.store.rules().first { $0.name == test.name })
            let before = world.content(world.watch(test))
            let report = try await engine.dryRun(rule)
            let changing = report.files.filter { $0.matches && !$0.steps.contains { $0.warning?.contains("skipped") == true } }
            let wanted = test.name == "switched off" ? AcceptanceFiles.all.subtracting(["Project"]) : test.expected
            #expect(Set(changing.map(\.name)) == wanted, "\(test.name): dry run")
            #expect(world.content(world.watch(test)) == before, "\(test.name): dry run changed something")
        }
        await engine.environmentChanged()
        for _ in 0..<3 { clock.advance(5); await engine.tick() }
        try world.verify()
        try await world.undoAll()
    }

    /// Stands in for the added date, which only macOS records.
    private struct AddedNow: PlatformServices {
        let base: any PlatformServices
        func moveToTrash(_ path: String) throws -> String { try base.moveToTrash(path) }
        func compress(_ path: String, to archivePath: String) throws { try base.compress(path, to: archivePath) }
        func dateAdded(of path: String) -> Date? { Date() }
        func setTags(_ tags: [String], at path: String) throws { try base.setTags(tags, at: path) }
    }

    #if os(macOS)
    private func world() throws -> World {
        try World(base: PathTools.canonical(try #require(environment["FILEMATE_BASE"])), platform: MacPlatform())
    }
    @Test(.enabled(if: isPhase("prepare"))) func prepare() throws { try world().prepare() }
    @Test(.enabled(if: isPhase("drop"))) func drop() throws { try world().drop() }
    @Test(.enabled(if: isPhase("verify"))) func verify() throws { try world().verify() }
    @Test(.enabled(if: isPhase("undo"))) func undo() async throws { try await world().undoAll() }
    #endif
}
