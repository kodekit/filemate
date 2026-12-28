import Foundation

/// Reverses a recorded step, and refuses when the files are no longer as FileMate left them.
/// Undo never deletes: copies and archives that it takes back go to the Trash.
struct UndoService {
    let platform: any PlatformServices

    /// - Returns: the paths that exist again, so that the engine does not treat them as new files.
    func undo(_ record: OperationRecord) throws -> [String] {
        switch record.type {
        case .move, .rename:
            try requireResult(record, exactly: false)
            try putBack(record.resultPath, to: record.originalPath)
            return [record.originalPath] + (try restoreReplaced(record))
        case .copy:
            guard try FileItem.read(record.originalPath) != nil else {
                throw FileMateError(.missing, "The original is gone, so the copy is the only one left and stays.")
            }
            try requireResult(record, exactly: true)
            _ = try platform.moveToTrash(record.resultPath)
            return [record.originalPath] + (try restoreReplaced(record))
        case .compress:
            try requireResult(record, exactly: true)
            if let trashed = record.originalInTrash { try putBack(trashed, to: record.originalPath) }
            guard try FileItem.read(record.originalPath) != nil else {
                throw FileMateError(.missing, "The original is gone, so the archive stays.")
            }
            _ = try platform.moveToTrash(record.resultPath)
            return [record.originalPath] + (try restoreReplaced(record))
        case .addTags, .removeTags:
            guard try FileItem.read(record.resultPath) != nil else { throw FileMateError.posix(2, record.resultPath) }
            guard platform.tags(at: record.resultPath) == record.newTags ?? [] else {
                throw FileMateError(.changed, "The tags were changed since then.")
            }
            try platform.setTags(record.previousTags ?? [], at: record.resultPath)
            return [record.resultPath]
        case .trash:
            try putBack(record.resultPath, to: record.originalPath)
            return [record.originalPath]
        }
    }

    private func requireResult(_ record: OperationRecord, exactly: Bool) throws {
        guard let item = try FileItem.read(record.resultPath) else {
            throw FileMateError(.missing, "“\(PathTools.name(of: record.resultPath))” is no longer where FileMate put it. If a later step moved it, undo that step first.")
        }
        guard let expected = record.resultFingerprint else { return }
        // Moving a file back is fine after an edit. Taking a copy away is not.
        let same = exactly ? item.fingerprint() == expected : item.inode == expected.inode
        guard same else {
            throw FileMateError(.changed, "“\(item.name)” was changed since then, so FileMate leaves it alone.")
        }
    }

    private func putBack(_ path: String, to original: String) throws {
        guard try FileItem.read(PathTools.parent(of: original)) != nil else {
            throw FileMateError(.unavailable, "The original folder “\(PathTools.abbreviated(PathTools.parent(of: original)))” is not available.")
        }
        do { try SafeFileOperations.moveExclusively(path, to: original) } catch let error as FileMateError {
            switch error.reason {
            case .missing: throw FileMateError(.missing, "“\(PathTools.name(of: original))” is no longer there to restore.")
            case .conflict: throw FileMateError(.conflict, "Another item named “\(PathTools.name(of: original))” is in the original place.")
            default: throw error
            }
        }
    }

    private func restoreReplaced(_ record: OperationRecord) throws -> [String] {
        guard let trashed = record.replacedItemInTrash else { return [] }
        do { try putBack(trashed, to: record.resultPath) } catch {
            throw FileMateError(.system, "The step was undone, but the replaced file is still in the Trash: \(error.localizedDescription)")
        }
        return [record.resultPath]
    }
}
