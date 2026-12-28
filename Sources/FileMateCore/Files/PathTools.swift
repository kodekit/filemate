import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Path helpers that work on plain strings and never touch the disk, except `canonical`.
public enum PathTools {
    public static func name(of path: String) -> String { (path as NSString).lastPathComponent }
    public static func parent(of path: String) -> String { (path as NSString).deletingLastPathComponent }
    public static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }

    /// True when `path` is `ancestor` or lies below it. Compares whole components and ignores
    /// case, because the default Mac file system does too.
    public static func isSameOrInside(_ path: String, _ ancestor: String) -> Bool {
        let p = path.lowercased(), a = ancestor.lowercased()
        return p == a || a == "/" || p.hasPrefix(a.hasSuffix("/") ? a : a + "/")
    }

    public static func isSame(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    /// The real path with symbolic links resolved, so that it equals what FSEvents reports.
    public static func canonical(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard let real = realpath(expanded, nil) else { return (expanded as NSString).standardizingPath }
        defer { free(real) }
        return String(cString: real)
    }

    /// Whether macOS lets FileMate read a folder. For a folder that does not exist yet, the nearest
    /// one above it counts. macOS asks the user here if it has not done so before, and this call
    /// waits for the answer, so never use it on the main thread.
    public static func isReadable(_ path: String) -> Bool {
        var current = path
        while true {
            if let directory = opendir(current) {
                closedir(directory)
                return true
            }
            if errno == EPERM || errno == EACCES { return false }
            guard errno == ENOENT, current != "/" else { return true }
            current = parent(of: current)
        }
    }

    /// Splits "Report.pdf" into "Report" and "pdf", and "logs.tar.gz" into "logs" and "tar.gz".
    /// Plain folders keep dots in their name.
    public static func split(_ name: String, isPlainFolder: Bool = false) -> (stem: String, ext: String) {
        guard !isPlainFolder, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        let ext = String(name[name.index(after: dot)...])
        guard !ext.isEmpty, !ext.contains(" ") else { return (name, "") }
        let stem = String(name[..<dot])
        if stem.lowercased().hasSuffix(".tar"), stem.count > 4 {
            return (String(stem.dropLast(4)), "tar.\(ext)")
        }
        return (stem, ext)
    }

    /// "/Users/me/Documents" as "~/Documents".
    public static func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        guard home != "/", isSameOrInside(path, home) else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
