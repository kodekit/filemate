import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Identifies the state of an item closely enough to notice that it was changed.
public struct Fingerprint: Codable, Hashable, Sendable {
    public var inode: UInt64
    public var size: Int64
    /// Nanoseconds since 1970. For a folder, the newest date in its tree.
    public var modified: Int64
    /// The number of items in a folder's tree, or 1 for a file.
    public var count: Int

    /// Ignores the inode, which some network and FAT volumes do not keep.
    func hasSameContent(as other: Fingerprint) -> Bool {
        size == other.size && modified == other.modified && count == other.count
    }
}

/// What one `lstat` call says about an item. Symbolic links are never followed.
public struct FileItem: Hashable, Sendable {
    public private(set) var path: String
    public private(set) var isDirectory: Bool
    public let isSymbolicLink: Bool
    public let isRegularFile: Bool
    public let inode: UInt64
    public let device: Int64
    public let size: Int64
    public let modifiedNanoseconds: Int64
    public let changedNanoseconds: Int64
    public let created: Date

    public var name: String { PathTools.name(of: path) }
    public var modified: Date { Date(timeIntervalSince1970: Double(modifiedNanoseconds) / 1e9) }

    /// A folder that Finder presents as one file, such as an app.
    public var isPackage: Bool { isDirectory && Self.isPackageName(name) }
    public var isPlainFolder: Bool { isDirectory && !isPackage }
    public var nameParts: (stem: String, ext: String) { PathTools.split(name, isPlainFolder: isPlainFolder) }

    /// - Returns: `nil` when nothing exists at `path`.
    /// - Throws: when something may exist but cannot be read.
    public static func read(_ path: String) throws -> FileItem? {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { return nil }
            throw FileMateError.posix(errno, path)
        }
        return FileItem(path: path, info: info)
    }

    static func require(_ path: String) throws -> FileItem {
        guard let item = try read(path) else { throw FileMateError.posix(ENOENT, path) }
        return item
    }

    private init(path: String, info: stat) {
        let type = info.st_mode & S_IFMT
        self.path = path
        isDirectory = type == S_IFDIR
        isSymbolicLink = type == S_IFLNK
        isRegularFile = type == S_IFREG
        inode = UInt64(info.st_ino)
        device = Int64(info.st_dev)
        size = Int64(info.st_size)
        #if canImport(Darwin)
        let (m, c, b) = (info.st_mtimespec, info.st_ctimespec, info.st_birthtimespec)
        #else
        let (m, c, b) = (info.st_mtim, info.st_ctim, info.st_mtim)
        #endif
        modifiedNanoseconds = Int64(m.tv_sec) * 1_000_000_000 + Int64(m.tv_nsec)
        changedNanoseconds = Int64(c.tv_sec) * 1_000_000_000 + Int64(c.tv_nsec)
        created = Date(timeIntervalSince1970: Double(b.tv_sec) + Double(b.tv_nsec) / 1e9)
    }

    /// The item as it would look after a planned step. Used by Dry Run only.
    func planned(at newPath: String, asArchive: Bool = false) -> FileItem {
        var copy = self
        copy.path = newPath
        if asArchive { copy.isDirectory = false }
        return copy
    }

    /// For a folder, `deep` walks the whole tree, so ask for it only when the answer is needed.
    public func fingerprint(deep: Bool = true) -> Fingerprint {
        var result = Fingerprint(inode: inode, size: isDirectory ? 0 : size, modified: modifiedNanoseconds, count: 1)
        guard isDirectory, deep, let walker = FileManager.default.enumerator(atPath: path) else { return result }
        while let relative = walker.nextObject() as? String {
            guard let child = try? FileItem.read(PathTools.join(path, relative)) else { continue }
            if !child.isDirectory { result.size += child.size }
            result.modified = max(result.modified, child.modifiedNanoseconds)
            result.count += 1
        }
        return result
    }

    static func isPackageName(_ name: String) -> Bool {
        packageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "prefpane", "qlgenerator", "mdimporter",
        "pkg", "mpkg", "rtfd", "pages", "numbers", "key", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary",
        "fcpbundle", "logicx", "band", "sparsebundle", "xcodeproj", "xcworkspace", "xcarchive", "playground",
        "scptd", "wdgt", "dsym", "download", "oo3", "ooutline", "graffle", "bbprojectd", "lproj",
    ]
}
