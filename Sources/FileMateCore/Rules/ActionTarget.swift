import Foundation

/// Where a step wants to put an item. Dry Run and the real run both ask here, so the preview
/// always describes what will happen.
struct ActionTarget {
    var directory: String
    var name: String
    var isPlainFolder: Bool
    var path: String { PathTools.join(directory, name) }

    init(_ action: RuleAction, item: FileItem, now: Date) throws {
        let values = NamePattern.Values(item: item, dateSource: action.dateSource, now: now)
        isPlainFolder = item.isPlainFolder
        directory = PathTools.parent(of: item.path)
        name = item.name
        switch action.type {
        case .move, .copy:
            directory = PathTools.canonical(action.destination)
            if !action.subfolder.isEmpty {
                for folder in try NamePattern(action.subfolder).folderNames(values) { directory = PathTools.join(directory, folder) }
            }
            // A folder cannot go into itself.
            if item.isDirectory, PathTools.isSameOrInside(directory, item.path) {
                throw FileMateError(.invalid, "“\(item.name)” cannot be put inside itself.")
            }
        case .rename: name = try NamePattern(action.pattern).fileName(values)
        case .compress:
            name = item.name + ".zip"
            isPlainFolder = false
            try NamePattern.check(name)
        case .addTags, .removeTags, .trash: break
        }
    }

    /// Explains why the directory cannot be used, or returns `nil` when it can.
    static func problem(with directory: String, createsMissing: Bool) -> FileMateError? {
        // Creating "/Volumes/Backup/…" while the disk is unplugged would fill the startup disk.
        let parts = directory.split(separator: "/")
        if parts.count >= 2, parts[0].lowercased() == "volumes", !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") {
            return FileMateError(.unavailable, "The disk “\(parts[1])” is not connected.")
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory) {
            return isDirectory.boolValue ? nil : FileMateError(.invalid, "“\(PathTools.name(of: directory))” is a file, not a folder.")
        }
        return createsMissing ? nil : FileMateError(.unavailable, "The destination folder “\(PathTools.abbreviated(directory))” does not exist.")
    }
}
