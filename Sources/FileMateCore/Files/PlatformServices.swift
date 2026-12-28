import Foundation

/// The few operations that only the operating system can do. Tests supply their own version.
public protocol PlatformServices: Sendable {
    /// Moves an item to the Trash and returns where it ended up.
    func moveToTrash(_ path: String) throws -> String
    /// Writes a ZIP archive of `path` to `archivePath`, which does not exist yet.
    func compress(_ path: String, to archivePath: String) throws
    func dateAdded(of path: String) -> Date?
    func setTags(_ tags: [String], at path: String) throws
}

extension PlatformServices {
    func tags(at path: String) -> [String] { ExtendedAttributes.tagNames(at: path) }
    func downloadSources(of path: String) -> [String] {
        ExtendedAttributes.strings(ExtendedAttributes.whereFroms, at: path)
    }
}

enum Subprocess {
    /// Runs a tool with an argument list. No shell is involved, so names are never interpreted.
    static func run(_ tool: String, _ arguments: [String], in directory: String? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: output.suffix(500), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileMateError(.system, text.isEmpty ? "\(PathTools.name(of: tool)) failed." : text)
        }
    }
}

#if canImport(Darwin)
/// The real macOS implementation.
public struct MacPlatform: PlatformServices {
    public init() {}

    public func moveToTrash(_ path: String) throws -> String {
        var result: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &result)
        guard let trashed = result?.path else {
            throw FileMateError(.system, "“\(PathTools.name(of: path))” was moved to the Trash, but macOS did not say where.")
        }
        return trashed
    }

    /// `ditto` ships with macOS, streams large files, and keeps Mac metadata the way Finder does.
    public func compress(_ path: String, to archivePath: String) throws {
        try Subprocess.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", path, archivePath])
    }

    public func dateAdded(of path: String) -> Date? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate
    }

    /// Goes through the system, which also keeps the color dots in Finder right.
    public func setTags(_ tags: [String], at path: String) throws {
        try (URL(fileURLWithPath: path) as NSURL).setResourceValue(tags as NSArray, forKey: .tagNamesKey)
    }
}
#endif
