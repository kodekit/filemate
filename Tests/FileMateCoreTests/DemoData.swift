import Foundation
import Testing
@testable import FileMateCore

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
