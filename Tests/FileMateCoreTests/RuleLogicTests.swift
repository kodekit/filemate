import Foundation
import Testing
@testable import FileMateCore

@Suite struct NamePatternTests {
    let date = Date(timeIntervalSince1970: 1_772_541_296) // 3 March 2026, 12:34:56 UTC
    func values(_ stem: String, _ ext: String) -> NamePattern.Values {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return .init(stem: stem, ext: ext, kind: .document, date: date, calendar: calendar)
    }

    @Test(arguments: [
        ("Invoice_{year}-{month}-{day}.pdf", "a", "pdf", "Invoice_2026-03-03.pdf"),
        ("{name}", "Report", "pdf", "Report.pdf"),
        ("{date} {name}", "Report", "pdf", "2026-03-03 Report.pdf"),
        ("{name}.{ext}", "Report", "pdf", "Report.pdf"),
        ("{name}.{ext}", "README", "", "README"),
        ("{name}.txt", "Report", "md", "Report.txt"),
        ("v1.2 {name}", "Report", "pdf", "v1.2 Report.pdf"),
        ("{name} 1.2", "Report", "pdf", "Report 1.2.pdf"),
        ("{NAME}_{time}", "a", "png", "a_12-34-56.png"),
        ("{name}", "{year}", "pdf", "{year}.pdf"),
        ("{name}", "logs", "tar.gz", "logs.tar.gz"),
    ])
    func fileNames(pattern: String, stem: String, ext: String, expected: String) throws {
        #expect(try NamePattern(pattern).fileName(values(stem, ext)) == expected)
    }

    @Test(arguments: ["", "   ", "{nope}", "{name", "name}", "a/b", "..", ".{name}", String(repeating: "x", count: 300)])
    func rejectsBadNames(pattern: String) {
        #expect(throws: FileMateError.self) { try NamePattern(pattern).fileName(values("a", "pdf")) }
    }

    @Test func subfolders() throws {
        #expect(try NamePattern("{year}/{month}").folderNames(values("a", "pdf")) == ["2026", "03"])
        #expect(try NamePattern("{type}").folderNames(values("a", "pdf")) == ["Documents"])
        #expect(throws: FileMateError.self) { try NamePattern("../{year}").folderNames(values("a", "pdf")) }
    }

    @Test func findsDateTokens() {
        #expect(PatternToken.hasDate(in: "a {Year}") && !PatternToken.hasDate(in: "{type} {name} year"))
    }

    @Test func splitsNames() {
        #expect(PathTools.split("a.tar.gz") == ("a", "tar.gz"))
        #expect(PathTools.split("Report v1.2 final") == ("Report v1.2 final", ""))
        #expect(PathTools.split(".hidden") == (".hidden", ""))
        #expect(PathTools.split("v1.2", isPlainFolder: true) == ("v1.2", ""))
    }

    @Test func freeNames() throws {
        let taken: Set = ["/d/a.pdf", "/d/a 2.pdf"]
        #expect(try FreeName.find("a.pdf", in: "/d", isPlainFolder: false) { taken.contains($0) } == "/d/a 3.pdf")
        let long = String(repeating: "é", count: 125) + ".pdf"
        let found = try FreeName.find(long, in: "/d", isPlainFolder: false) { $0 == "/d/" + long }
        #expect(PathTools.name(of: found).utf8.count <= 255)
    }
}

@Suite struct ConditionTests {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    func passes(_ condition: Condition, _ path: String, platform: (any PlatformServices)? = nil) throws -> Bool {
        ConditionEvaluator(platform: platform ?? box.platform).test(condition, try FileItem.require(path), box.clock.date)
    }

    @Test func names() throws {
        let file = try box.write("Inbox/Invoice March.PDF")
        for (op, text, expected) in [
            (ConditionOperator.contains, "invoice", true), (.contains, "april", false), (.doesNotContain, "april", true),
            (.equals, "invoice march", true), (.equals, "Invoice March.pdf", true), (.notEquals, "invoice march", false),
            (.startsWith, "INV", true), (.startsWith, "March", false), (.endsWith, "march", true), (.endsWith, ".pdf", true),
            (.matches, "*.tmp, inv*.pdf", true), (.matches, "invoice", false), (.matches, "Invoice?March.*", true),
        ] {
            #expect(try passes(Condition(.name, op, text: text), file) == expected, "\(op) \(text)")
        }
        // The two Unicode spellings of "é" are the same name.
        let accent = try box.write("Inbox/Cafe\u{301}.txt")
        #expect(try passes(Condition(.name, .equals, text: "Caf\u{e9}"), accent))
        #expect(try passes(Condition(.name, .matches, text: "caf\u{e9}*"), accent))
    }

    @Test func extensionsAndKinds() throws {
        let archive = try box.write("Inbox/logs.tar.gz")
        #expect(try passes(.ext("zip, .GZ"), archive))
        #expect(try passes(.ext("tar.gz"), archive))
        #expect(try passes(.ext("*.gz"), archive))
        #expect(try !passes(Condition(.fileExtension, .notEquals, text: "gz"), archive))
        #expect(try passes(Condition(.kind, .equals, kind: .archive), archive))
        let bare = try box.write("Inbox/README")
        #expect(try passes(Condition(.fileExtension, .notEquals, text: "pdf"), bare))
        #expect(try passes(Condition(.kind, .equals, kind: .other), bare))
        try box.write("Inbox/Tool.app/Contents/x")
        #expect(try passes(Condition(.itemType, isFolder: false), box.path("Inbox/Tool.app")))
        #expect(try passes(Condition(.kind, .equals, kind: .application), box.path("Inbox/Tool.app")))
        #expect(try passes(Condition(.itemType, isFolder: true), box.path("Inbox")))
    }

    @Test func sizes() throws {
        let file = try box.write("Inbox/a.bin", String(repeating: "x", count: 5000))
        #expect(try passes(Condition(.size, .greaterThan, number: 4, sizeUnit: .kilobytes), file))
        #expect(try !passes(Condition(.size, .lessThan, number: 5, sizeUnit: .kilobytes), file))
        #expect(try passes(Condition(.size, .between, number: 6, upperNumber: 4, sizeUnit: .kilobytes), file))
        #expect(try passes(Condition(.size, .greaterThan, number: 4, sizeUnit: .kilobytes), box.inbox))
    }

    @Test func dates() throws {
        let now = box.clock.date
        let old = try box.write("Inbox/old.txt", modified: now.addingTimeInterval(-40 * 86_400))
        #expect(try passes(Condition(.dateModified, .olderThan, amount: 30, timeUnit: .days), old))
        #expect(try passes(Condition(.dateModified, .olderThan, amount: 1, timeUnit: .months), old))
        #expect(try !passes(Condition(.dateModified, .withinLast, amount: 30, timeUnit: .days), old))
        #expect(try passes(Condition(.dateModified, .before, date: now), old))
        #expect(try !passes(Condition(.dateModified, .after, date: now), old))
        // "After" a day excludes that day, and so does "before".
        let same = Condition(.dateModified, .after, date: now.addingTimeInterval(-40 * 86_400))
        #expect(try !passes(same, old))
        let platform = TestPlatform(trash: box.path("Trash"), added: ["old.txt": now.addingTimeInterval(-60)])
        #expect(try passes(Condition(.dateAdded, .withinLast, amount: 5, timeUnit: .minutes), old, platform: platform))
        #expect(try !passes(Condition(.dateAdded, .olderThan, amount: 5, timeUnit: .minutes), old))
    }

    @Test func tagsAndSources() throws {
        let file = try box.write("Inbox/a.txt")
        #expect(try passes(Condition(.tag, .hasNot, text: "Work"), file))
        try ExtendedAttributes.setStrings(["Work\n6", "Red"], for: ExtendedAttributes.tags, at: file)
        #expect(try passes(Condition(.tag, .has, text: "work"), file))
        try ExtendedAttributes.setStrings(["https://cdn.example.com/a.txt"], for: ExtendedAttributes.whereFroms, at: file)
        #expect(try passes(Condition(.source, .contains, text: "Example.com"), file))
        #expect(try !passes(Condition(.source, .doesNotContain, text: "example.com"), file))
    }

    @Test func allAndAny() throws {
        let item = try FileItem.require(try box.write("Inbox/a.pdf"))
        let evaluator = ConditionEvaluator(platform: box.platform)
        var rule = Rule(conditions: [.ext("pdf"), Condition(.name, .contains, text: "zzz")])
        #expect(!evaluator.matches(rule, item, now: Date()))
        rule.matchMode = .any
        #expect(evaluator.matches(rule, item, now: Date()))
        #expect(evaluator.explain(rule, item, now: Date()).map(\.passed) == [true, false])
        rule.conditions = []
        #expect(!evaluator.matches(rule, item, now: Date()), "A rule without conditions must match nothing")
    }

    @Test func wildcardsStayFast() {
        let text = String(repeating: "a", count: 250), pattern = String(repeating: "*a", count: 100) + "b"
        #expect(!Wildcard.matches(text, pattern: pattern))
        #expect(Wildcard.matches("", pattern: "*"))
        #expect(!Wildcard.matches("a", pattern: ""))
    }
}

@Suite struct ValidatorTests {
    let box: Sandbox
    init() throws { box = try Sandbox() }

    func errors(_ change: (inout Rule) -> Void) -> [String] {
        var rule = Rule(folderID: box.folder.id, name: "R", conditions: [.isFile], actions: [RuleAction(.move, destination: box.path("Out"))])
        change(&rule)
        return RuleValidator.issues(in: rule, folders: [box.folder]).filter { $0.severity == .error }.map(\.message)
    }

    @Test func findsProblems() {
        #expect(errors { _ in }.isEmpty)
        #expect(errors { $0.name = " " }.count == 1)
        #expect(errors { $0.folderID = nil }.count == 1)
        #expect(errors { $0.conditions = [] }.count == 1)
        #expect(errors { $0.conditions = [Condition(.name, .contains, text: " ")] }.count == 1)
        #expect(errors { $0.conditions = [Condition(.size, .greaterThan, number: -1)] }.count == 1)
        #expect(errors { $0.conditions = [Condition(.dateAdded, .olderThan, amount: 0)] }.count == 1)
        #expect(errors { $0.actions = [] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.move)] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.move, destination: "relative")] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.trash), RuleAction(.addTags, tags: ["a"])] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.addTags, tags: [" "])] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.rename, pattern: "{oops}")] }.count == 1)
    }

    @Test func preventsLoops() {
        let inbox = box.inbox
        #expect(errors { $0.actions = [RuleAction(.move, destination: inbox)] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.move, destination: inbox, subfolder: "{type}")] }.isEmpty)
        #expect(errors { $0.includesSubfolders = true; $0.actions = [RuleAction(.copy, destination: inbox, subfolder: "{type}")] }.count == 1)
        #expect(errors { $0.actions = [RuleAction(.move, destination: inbox + "x")] }.isEmpty)
    }

    @Test func refusesSystemFolders() {
        for path in ["/", "/System/Library", "/Library", "/usr/bin", NSHomeDirectory() + "/Library/Preferences"] {
            #expect(RuleValidator.folderProblem(path) != nil, "\(path)")
        }
        #expect(RuleValidator.folderProblem(box.path("Out")) == nil)
        #expect(RuleValidator.folderProblem(box.inbox, existing: [box.folder]) != nil)
    }

    @Test(arguments: RuleTemplate.allCases) func templatesAreValid(template: RuleTemplate) {
        let rule = template.makeRule(folder: box.folder, home: box.base)
        #expect(RuleValidator.issues(in: rule, folders: [box.folder]).filter { $0.severity == .error } == [])
        #expect(!rule.isEnabled)
    }

    @Test func exchangesRules() throws {
        let rule = Rule(folderID: box.folder.id, name: "R", conditions: [Condition(.dateModified, .before, date: Date(timeIntervalSince1970: 1e9))], actions: [RuleAction(.trash)])
        let data = try RuleExchange.export(folders: [box.folder], rules: [rule])
        let known = try RuleExchange.import(data, existing: [box.folder])
        #expect(known.folders.isEmpty)
        #expect(known.rules[0].folderID == box.folder.id && known.rules[0].id != rule.id && !known.rules[0].isEnabled)
        #expect(known.rules[0].conditions[0].date == rule.conditions[0].date)
        let fresh = try RuleExchange.import(data, existing: [])
        #expect(fresh.folders.count == 1 && !fresh.folders[0].isEnabled && fresh.rules[0].folderID == fresh.folders[0].id)
        #expect(throws: FileMateError.self) { try RuleExchange.import(Data("{}".utf8), existing: []) }
    }

    @Test func readsRulesFromOlderVersions() throws {
        let rule = try JSONDecoder().decode(Rule.self, from: Data(#"{"name":"Old","actions":[{"type":"trash"}],"conditions":[{"attribute":"name","op":"contains"}]}"#.utf8))
        #expect(rule.name == "Old" && !rule.isEnabled && rule.actions[0].conflictPolicy == .renameIncoming)
    }
}
