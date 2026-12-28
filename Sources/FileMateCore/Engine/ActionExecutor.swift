import Foundation

enum StepResult {
    /// The step changed something.
    case performed(OperationRecord)
    /// Nothing had to change. Later steps go on.
    case unchanged(String)
    /// The conflict policy says to leave the item alone. Later steps do not run.
    case skipped(String)
}

/// Performs a single step on a single item.
struct ActionExecutor {
    let platform: any PlatformServices

    func perform(_ action: RuleAction, on path: String, now: Date) throws -> StepResult {
        let item = try FileItem.require(path)
        var record = OperationRecord(type: action.type, originalPath: path, resultPath: path)
        switch action.type {
        case .move, .copy, .rename, .compress:
            let target = try ActionTarget(action, item: item, now: now)
            if action.type != .copy, action.type != .compress, target.path == path {
                return .unchanged(action.type == .rename ? "The name is already right." : "The item is already there.")
            }
            if let problem = ActionTarget.problem(with: target.directory, createsMissing: action.createsMissingFolders) { throw problem }
            try FileManager.default.createDirectory(atPath: target.directory, withIntermediateDirectories: true)
            guard let result = try place(action, item, target, &record) else {
                return .skipped("“\(target.name)” already exists in \(PathTools.name(of: target.directory)).")
            }
            record.resultPath = result
            record.resultFingerprint = try FileItem.require(result).fingerprint(deep: action.type == .copy || action.type == .compress)
            if action.type == .compress, !action.keepsOriginal {
                do { record.originalInTrash = try platform.moveToTrash(path) } catch {
                    // Without this, a retry would leave a second archive behind.
                    try? FileManager.default.removeItem(atPath: result)
                    throw error
                }
            }
        case .addTags, .removeTags:
            let old = platform.tags(at: path)
            let changed = action.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let lowered = Set(changed.map { $0.lowercased() })
            var new = old
            if action.type == .addTags {
                for tag in changed where !new.contains(where: { $0.lowercased() == tag.lowercased() }) { new.append(tag) }
            } else {
                new.removeAll { lowered.contains($0.lowercased()) }
            }
            if new == old { return .unchanged("The tags are already right.") }
            try platform.setTags(new, at: path)
            record.previousTags = old
            record.newTags = new
        case .trash:
            record.resultPath = try platform.moveToTrash(path)
        }
        return .performed(record)
    }

    /// Puts the item, its copy or its archive at the target. Returns `nil` when it is skipped.
    private func place(_ action: RuleAction, _ item: FileItem, _ target: ActionTarget, _ record: inout OperationRecord) throws -> String? {
        // Copies and archives are finished under a hidden name before the target is touched.
        var ready = item.path
        if action.type == .compress {
            ready = SafeFileOperations.temporaryPath(in: target.directory)
        }
        defer { if action.type == .compress { try? FileManager.default.removeItem(atPath: ready) } }

        func put(at path: String) throws {
            switch action.type {
            case .copy: try SafeFileOperations.copyExclusively(ready, to: path)
            default: try SafeFileOperations.moveExclusively(ready, to: path)
            }
        }
        func occupant() throws -> FileItem? {
            guard let found = try FileItem.read(target.path) else { return nil }
            // A rename that only changes upper and lower case finds itself.
            return action.type == .rename && found.inode == item.inode && found.device == item.device ? nil : found
        }

        if action.conflictPolicy == .skip, try occupant() != nil { return nil }
        if action.type == .compress { try platform.compress(item.path, to: ready) }

        switch action.conflictPolicy {
        case .skip:
            do { try put(at: target.path) } catch let error as FileMateError where error.reason == .conflict { return nil }
            return target.path
        case .replace:
            if let existing = try occupant() {
                if existing.inode == item.inode, existing.device == item.device {
                    throw FileMateError(.invalid, "“\(item.name)” cannot replace itself.")
                }
                record.replacedItemInTrash = try platform.moveToTrash(target.path)
            }
            do { try put(at: target.path) } catch {
                if let trashed = record.replacedItemInTrash {
                    // Put the old file back. If that fails too, it is still safe in the Trash.
                    try? SafeFileOperations.moveExclusively(trashed, to: target.path)
                }
                throw error
            }
            return target.path
        case .renameIncoming:
            // Another program can take the name between the check and the move, so try again then.
            for _ in 0..<5 {
                let path = try occupant() == nil ? target.path
                    : FreeName.find(target.name, in: target.directory, isPlainFolder: target.isPlainFolder) { try FileItem.read($0) != nil }
                do { try put(at: path); return path } catch let error as FileMateError where error.reason == .conflict { continue }
            }
            throw FileMateError(.conflict, "“\(target.name)” keeps being created by another program.")
        }
    }
}
