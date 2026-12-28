import Foundation
import Testing
@testable import FileMateCore

/// Creates one enabled rule that moves videos from FILEMATE_ACCESS_FOLDER to its subfolder "Moved".
@Test(.enabled(if: ProcessInfo.processInfo.environment["FILEMATE_ACCESS_FOLDER"] != nil))
func createAccessData() throws {
    let environment = ProcessInfo.processInfo.environment
    let store = try Store(directory: try #require(environment["FILEMATE_BASE"]) + "/Data")
    let folder = WatchedFolder(path: PathTools.canonical(try #require(environment["FILEMATE_ACCESS_FOLDER"])))
    try store.save(folder)
    try store.save(Rule(folderID: folder.id, name: "Move videos", conditions: [Condition(.kind, kind: .video)],
                        actions: [RuleAction(.move, destination: folder.path + "/Moved")]))
}

/// Creates sample folders and rules for trying out the app. Runs only when asked:
/// FILEMATE_DEMO=/some/empty/folder swift test --filter createDemoData
@Test(.enabled(if: ProcessInfo.processInfo.environment["FILEMATE_DEMO"] != nil))
func createDemoData() throws {
    let base = PathTools.canonical(try #require(ProcessInfo.processInfo.environment["FILEMATE_DEMO"]))
    let store = try Store(directory: PathTools.join(base, "Data"))
    var folders: [WatchedFolder] = []
    for name in ["Downloads", "Desktop", "Documents", "Pictures"] {
        let path = PathTools.join(base, name)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        folders.append(WatchedFolder(path: path))
        try store.save(folders.last!)
    }
    for template in RuleTemplate.allCases {
        var rule = template.makeRule(folder: folders.first { $0.name == template.suggestedFolder }, home: base)
        rule.isEnabled = template != .cleanTemporaryFiles && template != .renameInvoices
        try store.save(rule)
    }
}
