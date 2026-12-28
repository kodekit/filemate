import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Moves and copies that cannot overwrite anything, even if another program creates a file with
/// the same name at the same moment.
enum SafeFileOperations {
    /// Renames within a volume and fails with `.conflict` when `target` exists.
    static func renameExclusively(_ source: String, to target: String) throws {
        if rename(source, target, exclusive: true) == 0 { return }
        let code = errno
        // "a.PDF" to "a.pdf" is the same item on a case-insensitive disk, not a conflict.
        if code == EEXIST, PathTools.isSame(source, target), let a = try FileItem.read(source),
           let b = try FileItem.read(target), a.inode == b.inode, a.device == b.device {
            guard rename(source, target, exclusive: false) == 0 else { throw FileMateError.posix(errno, target) }
            return
        }
        // Some network and FAT volumes have no exclusive rename. Check first there.
        if code == ENOTSUP || code == EINVAL || code == ENOSYS {
            guard try FileItem.read(target) == nil else { throw FileMateError.posix(EEXIST, target) }
            guard rename(source, target, exclusive: false) == 0 else { throw FileMateError.posix(errno, source) }
            return
        }
        throw FileMateError.posix(code, code == EEXIST ? target : source)
    }

    /// Copies next to the target under a hidden name, then renames it into place. A copy that is
    /// interrupted never looks finished.
    static func copyExclusively(_ source: String, to target: String) throws {
        let staging = temporaryPath(in: PathTools.parent(of: target))
        do {
            try copyVerified(source, to: staging)
            try renameExclusively(staging, to: target)
        } catch {
            try? FileManager.default.removeItem(atPath: staging)
            throw error
        }
    }

    /// Moves an item, and falls back to copy, verify, delete when the target is on another volume.
    static func moveExclusively(_ source: String, to target: String) throws {
        let item = try FileItem.require(source)
        let parent = try FileItem.require(PathTools.canonical(PathTools.parent(of: target)))
        if item.device == parent.device {
            return try renameExclusively(source, to: target)
        }
        try copyExclusively(source, to: target)
        do {
            try FileManager.default.removeItem(atPath: source)
        } catch {
            // The source may be partly gone, so the complete copy has to stay.
            throw FileMateError(.system, "“\(item.name)” was copied to \(PathTools.parent(of: target)), but the original could not be removed.")
        }
    }

    static func temporaryPath(in directory: String) -> String {
        PathTools.join(directory, ".filemate-\(UUID().uuidString)")
    }

    private static func copyVerified(_ source: String, to target: String) throws {
        let before = try FileItem.require(source).fingerprint()
        try FileManager.default.copyItem(atPath: source, toPath: target)
        let copy = try FileItem.require(target).fingerprint()
        let after = try FileItem.require(source).fingerprint()
        guard before == after else {
            throw FileMateError(.changed, "“\(PathTools.name(of: source))” changed while it was being copied.")
        }
        guard copy.size == before.size, copy.count == before.count else {
            throw FileMateError(.system, "The copy of “\(PathTools.name(of: source))” is incomplete.")
        }
    }

    private static func rename(_ source: String, _ target: String, exclusive: Bool) -> Int32 {
        #if canImport(Darwin)
        return exclusive ? renamex_np(source, target, UInt32(RENAME_EXCL)) : Darwin.rename(source, target)
        #else
        // Linux only runs the tests, so a plain check is enough here.
        if exclusive, access(target, F_OK) == 0 { errno = EEXIST; return -1 }
        return Glibc.rename(source, target)
        #endif
    }
}
