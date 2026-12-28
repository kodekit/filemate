import Foundation
@testable import FileMateCore

/// One rule with its own watched folder and destination, and what has to happen on disk.
/// Expected names are written out by hand, never taken from the code under test.
struct AcceptanceCase: Sendable {
    typealias Check = @Sendable (_ watch: String, _ out: String) -> [String]

    var name: String
    var rule: @Sendable (_ out: String) -> Rule
    /// The items that the rule has to act on. All others must stay untouched.
    var expected: Set<String>
    /// Files that exist in the destination beforehand.
    var existing: [String] = []
    /// Whether files are there before the app starts, as for a schedule.
    var startsWithFiles = false
    /// Replaces the standard check, which is "exactly the expected items moved to the destination".
    var check: Check?
}

enum AcceptanceFiles {
    static let all: Set<String> = [
        "photo.jpg", "picture.heic", "Screenshot 1.png", "clip.mp4", "movie.mov", "song.mp3", "report.pdf", "letter.docx",
        "sheet.xlsx", "notes.txt", "archive.zip", "logs.tar.gz", "installer.dmg", "data.unknownext", "README",
        "Old invoice.pdf", "Ümlaut café.txt", "Tool.app", "Project",
    ]
    static let folders: Set<String> = ["Project"]
    static let neverTouched: Set<String> = [".hidden.txt", "half.mp4.crdownload"]
    static let old = Date(timeIntervalSinceNow: -90 * 86_400)

    static func create(in folder: String, platform: any PlatformServices) throws {
        let files = FileManager.default
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for name in all.union(neverTouched).subtracting(["Tool.app", "Project"]) {
            let size = name == "clip.mp4" ? 3_000_000 : name == "photo.jpg" ? 200_000 : 20
            files.createFile(atPath: "\(folder)/\(name)", contents: Data(repeating: 65, count: size))
        }
        for path in ["Tool.app/Contents", "Project/Nested"] {
            try files.createDirectory(atPath: "\(folder)/\(path)", withIntermediateDirectories: true)
            files.createFile(atPath: "\(folder)/\(path)/inside.pdf", contents: Data("x".utf8))
        }
        try platform.setTags(["Work", "Keep"], at: "\(folder)/report.pdf")
        try ExtendedAttributes.setStrings(["https://www.example.com/notes.txt"], for: ExtendedAttributes.whereFroms, at: "\(folder)/notes.txt")
        try files.setAttributes([.modificationDate: old], ofItemAtPath: "\(folder)/Old invoice.pdf")
    }
}

private func names(_ folder: String) -> Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
}
private func problem(_ passed: Bool, _ text: String) -> [String] { passed ? [] : [text] }

extension AcceptanceCase {
    static func conditions(_ name: String, _ conditions: [Condition], any: Bool = false, _ expected: Set<String>) -> AcceptanceCase {
        AcceptanceCase(name: name, rule: { out in
            Rule(matchMode: any ? .any : .all, conditions: conditions, actions: [RuleAction(.move, destination: out)])
        }, expected: expected)
    }

    static func actions(_ name: String, on condition: Condition = Condition(.name, .equals, text: "notes.txt"), _ expected: Set<String> = ["notes.txt"],
                        existing: [String] = [], steps actions: @escaping @Sendable (String) -> [RuleAction], check: @escaping Check) -> AcceptanceCase {
        AcceptanceCase(name: name, rule: { Rule(conditions: [condition], actions: actions($0)) }, expected: expected, existing: existing, check: check)
    }

    private static let twoDaysAgo = Date(timeIntervalSinceNow: -2 * 86_400)
    private static let txt = Condition(.fileExtension, .equals, text: "txt")
    private static let pdf = Condition(.fileExtension, .equals, text: "pdf")
    private static let bothTexts: Set<String> = ["notes.txt", "Ümlaut café.txt"]
    private static let bothPDFs: Set<String> = ["report.pdf", "Old invoice.pdf"]
    private static let images: Set<String> = ["photo.jpg", "picture.heic", "Screenshot 1.png"]
    private static let year = String(Calendar.current.component(.year, from: Date()))

    static let conditionCases: [AcceptanceCase] = [
        .conditions("name contains", [Condition(.name, .contains, text: "REPORT")], ["report.pdf"]),
        .conditions("name does not contain", [Condition(.name, .doesNotContain, text: "o")],
                    ["picture.heic", "clip.mp4", "sheet.xlsx", "archive.zip", "installer.dmg", "README", "Ümlaut café.txt"]),
        .conditions("name is", [Condition(.name, .equals, text: "clip")], ["clip.mp4"]),
        .conditions("name is not", [Condition(.name, .notEquals, text: "README")], AcceptanceFiles.all.subtracting(["README"])),
        .conditions("name starts with", [Condition(.name, .startsWith, text: "old")], ["Old invoice.pdf"]),
        .conditions("name ends with", [Condition(.name, .endsWith, text: "café")], ["Ümlaut café.txt"]),
        .conditions("name matches pattern", [Condition(.name, .matches, text: "*.mp?, read*")], ["clip.mp4", "song.mp3", "README"]),
        .conditions("extension is", [Condition(.fileExtension, .equals, text: "JPG, .heic, gz")], ["photo.jpg", "picture.heic", "logs.tar.gz"]),
        .conditions("extension is not", [Condition(.fileExtension, .notEquals, text: "pdf"), Condition(.itemType)],
                    AcceptanceFiles.all.subtracting(bothPDFs).subtracting(["Project"])),
        .conditions("type image", [Condition(.kind, .equals, kind: .image)], images),
        .conditions("type document", [Condition(.kind, .equals, kind: .document)], bothTexts.union(bothPDFs).union(["letter.docx", "sheet.xlsx"])),
        .conditions("type video", [Condition(.kind, .equals, kind: .video)], ["clip.mp4", "movie.mov"]),
        .conditions("type audio", [Condition(.kind, .equals, kind: .audio)], ["song.mp3"]),
        .conditions("type archive", [Condition(.kind, .equals, kind: .archive)], ["archive.zip", "logs.tar.gz"]),
        .conditions("type app", [Condition(.kind, .equals, kind: .application)], ["installer.dmg", "Tool.app"]),
        .conditions("type folder", [Condition(.kind, .equals, kind: .folder)], ["Project"]),
        .conditions("type other", [Condition(.kind, .equals, kind: .other)], ["data.unknownext", "README"]),
        .conditions("type is not", [Condition(.kind, .notEquals, kind: .image)], AcceptanceFiles.all.subtracting(images)),
        .conditions("size greater", [Condition(.size, .greaterThan, number: 1)], ["clip.mp4"]),
        .conditions("size less", [Condition(.size, .lessThan, number: 100, sizeUnit: .kilobytes)], AcceptanceFiles.all.subtracting(["clip.mp4", "photo.jpg"])),
        .conditions("size between", [Condition(.size, .between, number: 100, upperNumber: 300, sizeUnit: .kilobytes)], ["photo.jpg"]),
        .conditions("modified older than", [Condition(.dateModified, .olderThan, amount: 30)], ["Old invoice.pdf"]),
        .conditions("modified within", [Condition(.dateModified, .withinLast, amount: 1), pdf], ["report.pdf"]),
        .conditions("modified before", [Condition(.dateModified, .before, date: twoDaysAgo)], ["Old invoice.pdf"]),
        .conditions("modified after", [Condition(.dateModified, .after, date: twoDaysAgo), pdf], ["report.pdf"]),
        .conditions("created older than", [Condition(.dateCreated, .olderThan, amount: 1, timeUnit: .months)], ["Old invoice.pdf"]),
        .conditions("created within", [Condition(.dateCreated, .withinLast, amount: 5, timeUnit: .hours), pdf], ["report.pdf"]),
        .conditions("created before", [Condition(.dateCreated, .before, date: twoDaysAgo)], ["Old invoice.pdf"]),
        .conditions("created after", [Condition(.dateCreated, .after, date: twoDaysAgo), pdf], ["report.pdf"]),
        .conditions("added within", [Condition(.dateAdded, .withinLast, amount: 1, timeUnit: .days), pdf], bothPDFs),
        .conditions("added older than", [Condition(.dateAdded, .olderThan, amount: 1, timeUnit: .days)], []),
        .conditions("added before", [Condition(.dateAdded, .before, date: twoDaysAgo)], []),
        .conditions("added after", [Condition(.dateAdded, .after, date: twoDaysAgo), txt], bothTexts),
        .conditions("has tag", [Condition(.tag, .has, text: "work")], ["report.pdf"]),
        .conditions("does not have tag", [Condition(.tag, .hasNot, text: "Work"), pdf], ["Old invoice.pdf"]),
        .conditions("is a file", [Condition(.itemType)], AcceptanceFiles.all.subtracting(["Project"])),
        .conditions("is a folder", [Condition(.itemType, isFolder: true)], ["Project"]),
        .conditions("downloaded from", [Condition(.source, .contains, text: "example.com")], ["notes.txt"]),
        .conditions("not downloaded from", [Condition(.source, .doesNotContain, text: "example.com"), txt], ["Ümlaut café.txt"]),
        .conditions("any condition", [Condition(.fileExtension, .equals, text: "mp3"), Condition(.name, .contains, text: "photo")], any: true, ["song.mp3", "photo.jpg"]),
    ]

    static func actionCases(_ platform: any PlatformServices) -> [AcceptanceCase] {
        [
            .actions("move into type folders", on: Condition(.itemType), AcceptanceFiles.all.subtracting(["Project"]),
                     steps: { [RuleAction(.move, destination: $0, subfolder: "{type}")] }) { _, out in
                problem(names(out + "/Images") == images, "Images holds \(names(out + "/Images"))")
                    + problem(names(out + "/Videos") == ["clip.mp4", "movie.mov"], "Videos holds \(names(out + "/Videos"))")
                    + problem(names(out) == ["Images", "Documents", "Videos", "Audio", "Archives", "Apps", "Other"], "Folders are \(names(out))")
            },
            .actions("move into date folders", steps: { [RuleAction(.move, destination: $0, subfolder: "{year}/{month}")] }) { _, out in
                problem(names("\(out)/\(year)").count == 1, "The year folder holds \(names("\(out)/\(year)"))")
            },
            .actions("copy", steps: { [RuleAction(.copy, destination: $0)] }) { watch, out in
                problem(names(out) == ["notes.txt"] && names(watch).contains("notes.txt"), "Copy or original is missing")
            },
            .actions("rename", steps: { _ in [RuleAction(.rename, pattern: "{year} {name} done")] }) { watch, _ in
                problem(names(watch).contains("\(year) notes done.txt") && !names(watch).contains("notes.txt"), "Folder holds \(names(watch))")
            },
            .actions("add tags", steps: { _ in [RuleAction(.addTags, tags: ["Red", "Project X"])] }) { watch, _ in
                problem(Set(platform.tags(at: watch + "/notes.txt")) == ["Red", "Project X"], "Tags are \(platform.tags(at: watch + "/notes.txt"))")
            },
            .actions("remove tags", on: Condition(.tag, .has, text: "Work"), ["report.pdf"], steps: { _ in [RuleAction(.removeTags, tags: ["work"])] }) { watch, _ in
                problem(platform.tags(at: watch + "/report.pdf") == ["Keep"], "Tags are \(platform.tags(at: watch + "/report.pdf"))")
            },
            .actions("compress", on: Condition(.name, .equals, text: "Project"), ["Project"], steps: { _ in [RuleAction(.compress)] }) { watch, _ in
                problem(names(watch).isSuperset(of: ["Project", "Project.zip"]), "Folder holds \(names(watch))")
            },
            .actions("compress and move", steps: { [RuleAction(.compress, keepsOriginal: false), RuleAction(.move, destination: $0)] }) { watch, out in
                problem(names(out) == ["notes.txt.zip"] && names(watch).isDisjoint(with: ["notes.txt", "notes.txt.zip"]), "Destination holds \(names(out))")
            },
            .actions("trash", steps: { _ in [RuleAction(.trash)] }) { watch, _ in
                problem(!names(watch).contains("notes.txt"), "The file is still there")
            },
            .actions("several steps", steps: { [RuleAction(.rename, pattern: "x {name}"), RuleAction(.addTags, tags: ["Done"]), RuleAction(.copy, destination: $0, subfolder: "Copy"), RuleAction(.move, destination: $0)] }) { _, out in
                problem(names(out) == ["Copy", "x notes.txt"] && names(out + "/Copy") == ["x notes.txt"], "Destination holds \(names(out))")
                    + problem(platform.tags(at: out + "/x notes.txt") == ["Done"], "The tag is missing")
            },
            .actions("name taken: number", existing: ["notes.txt"], steps: { [RuleAction(.move, destination: $0)] }) { _, out in
                problem(names(out) == ["notes.txt", "notes 2.txt"], "Destination holds \(names(out))")
                    + problem((try? String(contentsOfFile: out + "/notes.txt", encoding: .utf8)) == "existing", "The existing file was changed")
            },
            .actions("name taken: skip", [], existing: ["notes.txt"], steps: { [RuleAction(.move, destination: $0, conflictPolicy: .skip)] }) { watch, out in
                problem(names(watch).contains("notes.txt") && names(out) == ["notes.txt"], "Destination holds \(names(out))")
                    + problem((try? String(contentsOfFile: out + "/notes.txt", encoding: .utf8)) == "existing", "The existing file was changed")
            },
            .actions("name taken: replace", existing: ["notes.txt"], steps: { [RuleAction(.move, destination: $0, conflictPolicy: .replace)] }) { watch, out in
                problem(names(out) == ["notes.txt"] && !names(watch).contains("notes.txt"), "Destination holds \(names(out))")
                    + problem((try? String(contentsOfFile: out + "/notes.txt", encoding: .utf8)) != "existing", "The file was not replaced")
            },
            AcceptanceCase(name: "subfolders", rule: {
                Rule(includesSubfolders: true, conditions: [Condition(.name, .equals, text: "inside")], actions: [RuleAction(.move, destination: $0)])
            }, expected: ["inside.pdf"]) { watch, out in
                // The file in the app bundle has the same name and must stay.
                problem(names(out) == ["inside.pdf"] && names(watch + "/Project/Nested").isEmpty && names(watch + "/Tool.app/Contents") == ["inside.pdf"], "Destination holds \(names(out))")
            },
            AcceptanceCase(name: "schedule", rule: {
                Rule(runsOnAdded: false, schedule: .hour, conditions: [Condition(.kind, .equals, kind: .audio)], actions: [RuleAction(.move, destination: $0)])
            }, expected: ["song.mp3"], startsWithFiles: true),
            AcceptanceCase(name: "switched off", rule: {
                Rule(isEnabled: false, conditions: [Condition(.itemType)], actions: [RuleAction(.move, destination: $0)])
            }, expected: []),
            AcceptanceCase(name: "present before start", rule: {
                Rule(conditions: [Condition(.itemType)], actions: [RuleAction(.move, destination: $0)])
            }, expected: [], startsWithFiles: true),
        ]
    }
}
