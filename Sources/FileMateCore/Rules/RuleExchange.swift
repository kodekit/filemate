import Foundation

/// Reads and writes rules as a JSON file, for backups and for moving to another Mac.
public struct RuleExchange: Codable, Sendable {
    static let currentVersion = 1
    static let maximumBytes = 5_000_000

    var format = "filemate-rules"
    var version = RuleExchange.currentVersion
    public var folders: [WatchedFolder]
    public var rules: [Rule]

    public static func export(folders: [WatchedFolder], rules: [Rule]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(RuleExchange(folders: folders, rules: rules))
    }

    /// Everything arrives switched off and with new identifiers, so a file from somebody else
    /// cannot act or replace an existing rule before it has been reviewed.
    public static func `import`(_ data: Data, existing: [WatchedFolder]) throws -> RuleExchange {
        guard data.count <= maximumBytes else { throw FileMateError(.invalid, "This file is too large to be a rules file.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var file = try? decoder.decode(RuleExchange.self, from: data), file.format == "filemate-rules" else {
            throw FileMateError(.invalid, "This is not a FileMate rules file.")
        }
        guard file.version <= currentVersion else {
            throw FileMateError(.invalid, "This file was made by a newer version of FileMate.")
        }
        var newIDs: [UUID: UUID] = [:]
        var added: [WatchedFolder] = []
        for folder in file.folders {
            let path = PathTools.canonical(folder.path)
            if let known = (existing + added).first(where: { PathTools.isSame($0.path, path) }) {
                newIDs[folder.id] = known.id
            } else if RuleValidator.folderProblem(path) == nil {
                let new = WatchedFolder(path: path, isEnabled: false)
                newIDs[folder.id] = new.id
                added.append(new)
            }
        }
        file.folders = added
        file.rules = file.rules.map { rule in
            var new = rule.duplicated()
            new.name = rule.name
            new.folderID = rule.folderID.flatMap { newIDs[$0] }
            return new
        }
        return file
    }
}
