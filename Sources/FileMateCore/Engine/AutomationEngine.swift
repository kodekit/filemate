import Foundation

public enum FolderStatus: Hashable, Sendable {
    case watching, disabled, unavailable, denied

    public var title: String {
        switch self {
        case .watching: "Watching"
        case .disabled: "Off"
        case .unavailable: "Not available. FileMate resumes when it is back."
        case .denied: "macOS is blocking access to this folder"
        }
    }
}

public enum EngineEvent: Sendable {
    /// New lines for Activity.
    case activity([ActivityEntry])
    /// The status of a folder or of the queue changed.
    case status([UUID: FolderStatus], waiting: Int)
}

public struct RunSummary: Equatable, Sendable {
    public var completed = 0
    public var skipped = 0
    public var failed = 0
    public var wasCancelled = false
    /// Every step that changed a file, was skipped or failed.
    public var steps: [ActivityEntry] = []
    public init() {}
}

/// Watches folders and applies rules.
///
/// How repeated processing is prevented:
/// - The engine stores what it has seen. Only a difference to that record counts as a new or
///   modified file, so duplicate notifications have no effect, and changes that happen while
///   FileMate is closed are still found.
/// - Whatever a rule produces is recorded at once, so it never comes back as a new file.
/// - For one event, each rule handles a file at most once, even across several watched folders.
/// - Files that are present when a folder is added are recorded but not touched.
public actor AutomationEngine {
    #if canImport(Darwin)
    // File work blocks, so it runs on its own low-priority queue instead of Swift's shared threads.
    private nonisolated let queue = DispatchSerialQueue(label: "FileMate.Engine", qos: .utility)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    #endif

    private enum Trigger { case added, modified }

    private struct Waiting {
        var folderID: UUID
        var trigger: Trigger
        var fingerprint: Fingerprint
        var stableSince: Date
    }

    private struct FolderState {
        var folder: WatchedFolder
        /// Enabled rules in the order shown.
        var rules: [Rule]
        var status: FolderStatus = .watching
        var isDeep: Bool { rules.contains { $0.includesSubfolders } }
        var root: String { folder.path }
    }

    private struct RunOutcome {
        enum Result { case completed, skipped, failed, unchanged }
        var result = Result.unchanged
        /// Where the item is now, or `nil` when it went to the Trash.
        var path: String?
        /// Copies and archives that were created on the way.
        var extras: [String] = []
        var steps: [ActivityEntry] = []
    }

    private let store: Store
    private let platform: any PlatformServices
    private let watcher: any FolderWatching
    private let now: @Sendable () -> Date
    private let onEvent: @Sendable (EngineEvent) -> Void
    private let executor: ActionExecutor
    private let evaluator: ConditionEvaluator
    private let homeFolders: Set<String>

    private var states: [UUID: FolderState] = [:]
    private var allRules: [Rule] = []
    private var allFolders: [WatchedFolder] = []
    private var outputFolders: Set<String> = []
    private var waiting: [String: Waiting] = [:]
    private var preferences = Preferences()
    private var timer: Task<Void, Never>?
    private var isTicking = false
    /// Folders whose automation waits while a preview is open. The keys identify the previews.
    private var holds: [UUID: UUID] = [:]
    private var lastPrune = Date.distantPast
    private var isRunning = false

    public init(
        store: Store, platform: any PlatformServices, watcher: any FolderWatching,
        now: @escaping @Sendable () -> Date = { Date() }, onEvent: @escaping @Sendable (EngineEvent) -> Void = { _ in }
    ) {
        self.store = store
        self.platform = platform
        self.watcher = watcher
        self.now = now
        self.onEvent = onEvent
        executor = ActionExecutor(platform: platform)
        evaluator = ConditionEvaluator(platform: platform)
        let home = PathTools.canonical(NSHomeDirectory())
        homeFolders = Set(["Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
            .map { PathTools.join(home, $0).lowercased() })
    }

    // MARK: Lifecycle

    public func start() {
        isRunning = true
        attempt("Resetting failed files") { try store.clearFailures() }
        reload()
    }

    public func stop() {
        isRunning = false
        timer?.cancel()
        watcher.stop()
    }

    /// Reads folders, rules and preferences again. Call it after any change to them.
    public func reload() {
        preferences = store.preferences
        attempt("Loading rules") {
            allFolders = try store.folders()
            allRules = try store.rules()
            outputFolders = try store.outputFolders()
        }
        var new: [UUID: FolderState] = [:]
        for folder in allFolders {
            let rules = allRules.filter { $0.isEnabled && $0.folderID == folder.id }
            if folder.isEnabled {
                new[folder.id] = FolderState(folder: folder, rules: rules, status: states[folder.id]?.status ?? .watching)
            } else {
                // Turning a folder on again starts fresh instead of sorting everything it missed.
                attempt("Turning off \(folder.name)") {
                    if try store.baseline(of: folder.id) != nil {
                        try store.setBaseline(nil, of: folder.id)
                        try store.forgetAll(in: folder.id)
                    }
                }
            }
        }
        states = new
        waiting = waiting.filter { new[$0.value.folderID] != nil }
        for rule in allRules { attempt("Scheduling \(rule.name)") { try prepareSchedule(rule) } }
        // Watching starts before the check below, so nothing can slip through between the two.
        watcher.watch(new.values.map(\.root).sorted()) { [weak self] change in
            guard let self else { return }
            Task { await self.handle(change) }
        }
        checkAllFolders()
        reschedule()
    }

    /// A disk was connected or removed, or the Mac woke up.
    public func environmentChanged() {
        attempt("Resetting failed files") { try store.clearFailures() }
        checkAllFolders()
        reschedule()
    }

    private func handle(_ change: FolderChange) {
        guard isRunning else { return }
        switch change {
        case .everything: checkAllFolders()
        case .directories(let paths):
            guard !preferences.isPaused else { return }
            for state in states.values {
                for path in paths where PathTools.isSameOrInside(path, state.root) && covers(state, path) {
                    check(state.folder.id, directory: path)
                }
            }
        }
        publishStatus()
        reschedule()
    }

    // MARK: Finding changes

    private func checkAllFolders() {
        for id in states.keys { check(id, directory: nil) }
        publishStatus()
    }

    /// Compares a directory with the record of it. Without a directory, checks the whole folder.
    private func check(_ id: UUID, directory: String?) {
        guard let state = states[id] else { return }
        let previous = state.status
        do {
            guard let root = try FileItem.read(state.root), root.isDirectory else {
                throw FileMateError(.unavailable, "“\(state.folder.name)” is not available.")
            }
            let depth: Store.Baseline.Depth = state.isDeep ? .deep : .shallow
            let baseline = try store.baseline(of: id)
            if let baseline, baseline.rootInode == root.inode {
                if baseline.depth != depth {
                    let nested = depth == .deep
                        ? try list(state.root).flatMap { tree(PathTools.join(state.root, $0), includingSelf: false) } : []
                    try store.transaction {
                        if depth == .deep {
                            for item in nested { try store.setKnown(snapshot(item), path: item.path, in: id) }
                        } else {
                            try store.forgetAll(in: id, below: state.root)
                        }
                        try store.setBaseline(.init(rootInode: root.inode, depth: depth), of: id)
                    }
                }
                if !preferences.isPaused {
                    try compare(state, directory: directory ?? state.root, recursively: directory == nil)
                } else {
                    // Listing still shows whether the folder can be read.
                    _ = try list(state.root)
                }
            } else {
                // A new folder, or a different one at the same path. Record it, touch nothing.
                // The disk is read before the transaction, so a large folder does not block the window.
                let paths = try list(state.root).map { PathTools.join(state.root, $0) }
                let items = state.isDeep ? paths.flatMap { tree($0, includingSelf: true) } : paths.compactMap(readable)
                try store.transaction {
                    try store.forgetAll(in: id)
                    for item in items { try store.setKnown(snapshot(item), path: item.path, in: id) }
                    try store.setBaseline(.init(rootInode: root.inode, depth: depth), of: id)
                }
            }
            states[id]?.status = .watching
        } catch {
            // Keep the record: an unplugged disk must not make all its files look new later.
            let reason = (error as? FileMateError)?.reason
            states[id]?.status = reason == .denied ? .denied : .unavailable
        }
        if let status = states[id]?.status, status != previous {
            store.log(status == .watching ? .info : .warning, "\(state.folder.name): \(status.title)", context: state.root, date: now())
        }
    }

    private func compare(_ state: FolderState, directory: String, recursively: Bool) throws {
        let id = state.folder.id
        let names: [String]
        do { names = try list(directory) } catch {
            // A subfolder that disappeared is noticed when its parent is compared.
            if PathTools.isSame(directory, state.root) { throw error }
            return
        }
        let known = try store.known(in: id, parent: directory)
        var present: Set<String> = []
        for name in names {
            let path = PathTools.join(directory, name)
            present.insert(name)
            guard let item = readable(path) else { continue }
            let old = known[name]
            if state.isDeep, item.isPlainFolder, recursively || old == nil {
                try compare(state, directory: path, recursively: true)
            }
            if let old {
                if old.changed == item.changedNanoseconds, old.size == item.size, old.modified == item.modifiedNanoseconds { continue }
                let current = snapshot(item)
                if old.size == current.size, old.modified == current.modified, old.tags == current.tags {
                    try store.setKnown(current, path: path, in: id)
                    continue
                }
                enqueue(item, id, .modified)
            } else {
                enqueue(item, id, .added)
            }
        }
        for name in known.keys where !present.contains(name) {
            let path = PathTools.join(directory, name)
            try store.forget(path, in: id)
            waiting[key(path, id)] = nil
        }
    }

    private func enqueue(_ item: FileItem, _ folderID: UUID, _ trigger: Trigger) {
        let key = key(item.path, folderID)
        guard waiting[key] == nil else { return }
        waiting[key] = Waiting(folderID: folderID, trigger: trigger, fingerprint: item.fingerprint(), stableSince: now())
    }

    /// The names in a directory that FileMate cares about.
    private func list(_ directory: String) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory).filter { !IncomingFilter.ignores($0) }.sorted()
        } catch {
            let exists = (try? FileItem.read(directory)).flatMap { $0 } != nil
            throw FileMateError(exists ? .denied : .unavailable, error.localizedDescription)
        }
    }

    /// Reads an item. Symbolic links, sockets and the like are left alone.
    private func readable(_ path: String) -> FileItem? {
        guard let item = (try? FileItem.read(path)).flatMap({ $0 }), item.isRegularFile || item.isDirectory else { return nil }
        return item
    }

    private func snapshot(_ item: FileItem) -> KnownItem {
        KnownItem(size: item.size, modified: item.modifiedNanoseconds, changed: item.changedNanoseconds,
                  tags: platform.tags(at: item.path).joined(separator: "\n"))
    }

    /// The item and everything below it that FileMate cares about.
    private func tree(_ path: String, includingSelf: Bool) -> [FileItem] {
        guard let item = readable(path) else { return [] }
        let below = item.isPlainFolder ? ((try? list(path)) ?? []).flatMap { tree(PathTools.join(path, $0), includingSelf: true) } : []
        return (includingSelf ? [item] : []) + below
    }

    /// Whether changes directly inside `directory` matter to the folder.
    private func covers(_ state: FolderState, _ directory: String) -> Bool {
        if PathTools.isSame(directory, state.root) { return true }
        guard state.isDeep else { return false }
        let below = directory.dropFirst(state.root.count).split(separator: "/").map(String.init)
        return !below.contains { IncomingFilter.ignores($0) || FileItem.isPackageName($0) }
    }

    private func isInScope(_ path: String, _ state: FolderState) -> Bool {
        PathTools.isSameOrInside(path, state.root) && covers(state, PathTools.parent(of: path))
    }

    private func key(_ path: String, _ folderID: UUID) -> String { "\(folderID.uuidString)|\(path)" }

    // MARK: Timed work

    /// Handles finished files, due schedules and housekeeping. The timer calls this. Tests call it directly.
    public func tick() async {
        guard !isTicking else { return }
        isTicking = true
        if states.values.contains(where: { $0.status != .watching }) { checkAllFolders() }
        if !preferences.isPaused {
            await processWaiting()
            await runDueSchedules()
        }
        if now().timeIntervalSince(lastPrune) > 86_400 {
            lastPrune = now()
            attempt("Removing old activity") { try store.prune(now: now()) }
        }
        isTicking = false
        publishStatus()
        reschedule()
    }

    private func reschedule() {
        timer?.cancel()
        guard isRunning else { return }
        var delay: TimeInterval = 6 * 3600
        if !waiting.isEmpty, !preferences.isPaused { delay = TimeInterval(max(1, preferences.settleSeconds)) }
        if states.values.contains(where: { $0.status != .watching }) { delay = min(delay, 60) }
        if !preferences.isPaused {
            for state in states.values where state.status == .watching {
                for rule in state.rules where !holds.values.contains(state.folder.id) {
                    if let due = dueDate(rule) { delay = min(delay, max(0.5, due.timeIntervalSince(now()))) }
                }
            }
        }
        // The tolerance lets macOS group wake-ups, which saves energy.
        let pause = Duration.seconds(delay), tolerance = Duration.seconds(min(30, delay / 5))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: pause, tolerance: tolerance, clock: .continuous) } catch { return }
            await self?.tick()
        }
    }

    private func processWaiting() async {
        for key in waiting.keys.sorted() {
            guard !preferences.isPaused, var entry = waiting[key], !holds.values.contains(entry.folderID) else { continue }
            let path = String(key.drop { $0 != "|" }.dropFirst())
            guard let item = readable(path) else { waiting[key] = nil; continue }
            let fingerprint = item.fingerprint()
            if !fingerprint.hasSameContent(as: entry.fingerprint) || IncomingFilter.isStillArriving(item) {
                entry.fingerprint = fingerprint
                entry.stableSince = now()
                waiting[key] = entry
                continue
            }
            guard now().timeIntervalSince(entry.stableSince) >= TimeInterval(preferences.settleSeconds) else { continue }
            waiting[key] = nil
            // Recording first means that a crash cannot make a rule run twice on the same file.
            attempt("Recording \(item.name)") { try store.setKnown(snapshot(item), path: path, in: entry.folderID) }
            var visited: Set<UUID> = []
            applyRules(to: path, in: entry.folderID, entry.trigger, &visited)
            await Task.yield()
        }
    }

    private func prepareSchedule(_ rule: Rule) throws {
        let last = try store.lastRun(of: rule.id)
        if rule.isEnabled, rule.schedule != nil {
            if last == nil { try store.setLastRun(now(), of: rule.id) }
        } else if last != nil {
            try store.setLastRun(nil, of: rule.id)
        }
    }

    private func dueDate(_ rule: Rule) -> Date? {
        guard let schedule = rule.schedule, var last = try? store.lastRun(of: rule.id) else { return nil }
        if last > now() {
            // The clock was set back. Start a new interval instead of waiting for a far future.
            last = now()
            attempt("Scheduling \(rule.name)") { try store.setLastRun(last, of: rule.id) }
        }
        return last.addingTimeInterval(schedule.seconds)
    }

    private func runDueSchedules() async {
        for rule in allRules where rule.isEnabled {
            guard let folderID = rule.folderID, !holds.values.contains(folderID),
                  let state = states[folderID], state.status == .watching, let due = dueDate(rule), due <= now() else { continue }
            attempt("Scheduling \(rule.name)") { try store.setLastRun(now(), of: rule.id) }
            var isIncomplete = false
            for path in items(for: rule, in: state.root) {
                guard states[folderID]?.rules.contains(rule) == true else { break }
                guard !preferences.isPaused, !holds.values.contains(folderID) else { isIncomplete = true; break }
                guard waiting[key(path, folderID)] == nil, let item = candidate(path, for: rule),
                      !IncomingFilter.isStillArriving(item), (try? store.isHandled(item, by: rule.id)) == false,
                      evaluator.matches(rule, item, now: now()) else { continue }
                guard abs(now().timeIntervalSince(item.modified)) >= TimeInterval(preferences.settleSeconds) else { isIncomplete = true; continue }
                var visited: Set<UUID> = [rule.id]
                let outcome = perform(rule, on: path)
                follow(outcome, &visited)
                await Task.yield()
            }
            if isIncomplete, let schedule = rule.schedule {
                // Files that changed a moment ago, or that a pause left over, should not wait for a whole interval.
                let retry = now().addingTimeInterval(TimeInterval(max(10, preferences.settleSeconds)))
                attempt("Scheduling \(rule.name)") { try store.setLastRun(retry.addingTimeInterval(-schedule.seconds), of: rule.id) }
            }
        }
    }

    // MARK: Applying rules

    /// Runs the folder's rules on one item, in order, until one takes the item away.
    private func applyRules(to start: String, in folderID: UUID, _ trigger: Trigger, _ visited: inout Set<UUID>) {
        guard let state = states[folderID] else { return }
        var path = start
        for rule in state.rules where !visited.contains(rule.id) {
            guard trigger == .added ? rule.runsOnAdded : rule.runsOnModified else { continue }
            guard rule.includesSubfolders || PathTools.isSame(PathTools.parent(of: path), state.root) else { continue }
            guard let item = candidate(path, for: rule), evaluator.matches(rule, item, now: now()) else { continue }
            visited.insert(rule.id)
            var outcome = perform(rule, on: path)
            if outcome.result == .failed || outcome.result == .skipped { return follow(outcome, &visited) }
            guard let next = outcome.path, isInScope(next, state) else { return follow(outcome, &visited) }
            path = next
            outcome.path = nil
            follow(outcome, &visited)
        }
    }

    /// Gives results that landed in a watched folder to that folder's rules. `visited` keeps two
    /// rules from passing a file back and forth.
    private func follow(_ outcome: RunOutcome, _ visited: inout Set<UUID>) {
        guard outcome.result != .failed, outcome.result != .skipped else { return }
        for path in outcome.extras + [outcome.path].compactMap({ $0 }) {
            for state in states.values.sorted(by: { $0.root < $1.root }) where isInScope(path, state) {
                applyRules(to: path, in: state.folder.id, .added, &visited)
            }
        }
    }

    /// The item at `path`, unless it is one that no rule may touch.
    private func candidate(_ path: String, for rule: Rule) -> FileItem? {
        guard let item = readable(path) else { return nil }
        guard item.isDirectory else { return item }
        if homeFolders.contains(path.lowercased()) { return nil }
        // Moving a folder that holds a watched folder or a destination would break other rules.
        let anchors = allFolders.map(\.path) + (allRules + [rule]).flatMap { $0.actions.filter { $0.type.usesDestination }.map(\.destination) }
        if anchors.contains(where: { !$0.isEmpty && PathTools.isSameOrInside($0, path) }) { return nil }
        if outputFolders.contains(where: { PathTools.isSameOrInside($0, path) }) { return nil }
        return item
    }

    /// Runs the steps of a rule on one item and records every one of them.
    private func perform(_ rule: Rule, on start: String, from firstStep: Int = 0) -> RunOutcome {
        let runID = UUID()
        var outcome = RunOutcome(path: start)
        var entries: [ActivityEntry] = []
        var handled = Store.HandledResult.done
        steps: for (index, action) in rule.actions.enumerated().dropFirst(firstStep) {
            guard let path = outcome.path else { break }
            var entry = ActivityEntry(
                id: UUID(), runID: runID, date: now(), ruleID: rule.id, ruleName: rule.name, action: action.type, step: index,
                status: .successful, originalPath: path, resultPath: nil, message: "", operation: nil, isUndone: false)
            do {
                switch try executor.perform(action, on: path, now: now()) {
                case .performed(let operation):
                    entry.operation = operation
                    entry.resultPath = operation.resultPath
                    outcome.result = .completed
                    remember(operation, rule, action, &outcome)
                case .unchanged:
                    continue steps
                case .skipped(let reason):
                    entry.status = .skipped
                    entry.message = reason
                    outcome.result = .skipped
                }
            } catch {
                entry.status = .failed
                handled = (error as? FileMateError)?.reason == .unavailable && entries.isEmpty ? .blocked : .failed
                entry.message = error.localizedDescription
                outcome.result = .failed
                store.log(.error, "\(rule.name): \(action.type.title) failed. \(error.localizedDescription)", context: path, date: now())
            }
            entries.append(entry)
            if entry.status != .successful { break }
        }
        attempt("Saving activity") {
            try store.transaction { for entry in entries { try store.add(entry) } }
        }
        for path in [outcome.path].compactMap({ $0 }) + outcome.extras {
            guard let item = readable(path) else { continue }
            attempt("Recording \(item.name)") { try store.setHandled(item, by: rule.id, result: handled) }
        }
        if !entries.isEmpty { onEvent(.activity(entries)) }
        outcome.steps = entries
        return outcome
    }

    /// Updates the engine's record so that its own changes are not taken for new files.
    private func remember(_ operation: OperationRecord, _ rule: Rule, _ action: RuleAction, _ outcome: inout RunOutcome) {
        attempt("Recording the result") {
            switch operation.type {
            case .move, .rename:
                try forget(operation.originalPath)
                outcome.path = operation.resultPath
            case .copy: outcome.extras.append(operation.resultPath)
            case .compress:
                if action.keepsOriginal {
                    outcome.extras.append(operation.resultPath)
                } else {
                    try forget(operation.originalPath)
                    outcome.path = operation.resultPath
                }
            case .trash:
                try forget(operation.originalPath)
                outcome.path = nil
                return
            case .addTags, .removeTags: break
            }
            try register(operation.resultPath)
            if action.type.usesDestination {
                let folder = PathTools.parent(of: operation.resultPath)
                // The watched folder itself is protected anyway.
                if outputFolders.insert(folder).inserted { try store.addOutputFolder(folder, of: rule.id) }
            }
        }
    }

    private func forget(_ path: String) throws {
        for state in states.values where PathTools.isSameOrInside(path, state.root) { try store.forget(path, in: state.folder.id) }
    }

    /// Records a path, and the subfolders that were created on the way to it, as already seen.
    private func register(_ path: String) throws {
        for state in states.values where PathTools.isSameOrInside(path, state.root) {
            var current = path
            while !PathTools.isSame(current, state.root), current.count > state.root.count {
                if isInScope(current, state) {
                    let items = current == path && state.isDeep ? tree(current, includingSelf: true) : [readable(current)].compactMap { $0 }
                    for item in items { try store.setKnown(snapshot(item), path: item.path, in: state.folder.id) }
                }
                current = PathTools.parent(of: current)
            }
        }
    }

    // MARK: Commands

    public func setPaused(_ paused: Bool) {
        store.preferences.isPaused = paused
        preferences.isPaused = paused
        // Waiting files are found again on resume, because they were not recorded yet.
        waiting = [:]
        if !paused { checkAllFolders() }
        publishStatus()
        reschedule()
    }

    /// Keeps automatic rules away from a folder while a preview of it is open. Otherwise they could
    /// move a file that the preview has just listed. Files that arrive meanwhile wait.
    public func hold(_ folderID: UUID, for preview: UUID) {
        holds[preview] = folderID
        reschedule()
    }

    public func release(_ preview: UUID) {
        guard holds.removeValue(forKey: preview) != nil else { return }
        reschedule()
    }

    /// Evaluates a rule without changing anything. The rule does not have to be saved.
    public func dryRun(_ rule: Rule) async throws -> DryRunReport {
        let root = try folder(for: rule)
        _ = try list(root)
        var runner = DryRunner(platform: platform)
        var matching: [DryRunFile] = [], others: [DryRunFile] = []
        var matchCount = 0, checked = 0
        for path in items(for: rule, in: root) {
            guard let item = candidate(path, for: rule) else { continue }
            checked += 1
            if evaluator.matches(rule, item, now: now()) {
                matchCount += 1
                let steps = runner.plan(rule, for: item, now: now())
                if matching.count < 2000 {
                    matching.append(DryRunFile(path: path, matches: true, conditions: evaluator.explain(rule, item, now: now()), steps: steps))
                }
            } else if others.count < 500 {
                others.append(DryRunFile(path: path, matches: false, conditions: evaluator.explain(rule, item, now: now()), steps: []))
            }
            if checked.isMultiple(of: 100) {
                await Task.yield()
                try Task.checkCancellation()
            }
        }
        return DryRunReport(files: matching + others, matchCount: matchCount, checkedCount: checked)
    }

    /// Applies a rule to everything that is in its folder now. Cancel the calling task to stop
    /// after the current file.
    public func runNow(_ rule: Rule, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> RunSummary {
        let root = try folder(for: rule)
        _ = try list(root)
        // The list is fixed before the first change, so results of this run are not picked up again.
        let paths = items(for: rule, in: root)
        var summary = RunSummary()
        for (index, path) in paths.enumerated() {
            if Task.isCancelled { summary.wasCancelled = true; break }
            if let item = candidate(path, for: rule), !IncomingFilter.isStillArriving(item), evaluator.matches(rule, item, now: now()) {
                if let id = rule.folderID, states[id] != nil {
                    waiting[key(path, id)] = nil
                    attempt("Recording \(item.name)") { try store.setKnown(snapshot(item), path: path, in: id) }
                }
                let outcome = perform(rule, on: path)
                summary.steps += outcome.steps
                switch outcome.result {
                case .completed: summary.completed += 1
                case .skipped, .unchanged: summary.skipped += 1
                case .failed: summary.failed += 1
                }
            }
            progress(index + 1, paths.count)
            await Task.yield()
        }
        reschedule()
        return summary
    }

    /// Runs a failed step again, together with the steps after it.
    public func retry(_ id: UUID) throws {
        guard let entry = try store.activity(id: id), entry.status == .failed else { return }
        guard let rule = try store.rules().first(where: { $0.id == entry.ruleID }), rule.actions.indices.contains(entry.step),
              rule.actions[entry.step].type == entry.action else {
            throw FileMateError(.changed, "The rule was changed or deleted since then, so this step cannot be repeated.")
        }
        guard let item = candidate(entry.originalPath, for: rule) else { throw FileMateError(.missing, "“\(entry.fileName)” is no longer there.") }
        // After the first step the file no longer looks as the conditions expect.
        guard entry.step > 0 || evaluator.matches(rule, item, now: now()) else {
            throw FileMateError(.changed, "“\(entry.fileName)” does not match the rule anymore.")
        }
        try store.deleteActivity(id)
        _ = perform(rule, on: entry.originalPath, from: entry.step)
    }

    public func undo(_ id: UUID) throws {
        guard let entry = try store.activity(id: id), entry.canUndo else { return }
        try reverse(entry)
    }

    /// Undoes all steps that one rule performed on one file, last step first.
    public func undoRun(_ runID: UUID) throws {
        for entry in try store.activity(runID: runID).reversed() where entry.canUndo { try reverse(entry) }
    }

    private func reverse(_ entry: ActivityEntry) throws {
        guard let operation = entry.operation else { return }
        let restored = try UndoService(platform: platform).undo(operation)
        try store.markUndone(entry.id)
        try forget(operation.resultPath)
        for path in restored {
            try register(path)
            // Otherwise the next scheduled run would repeat what was just undone.
            if let item = readable(path) { try store.setHandled(item, by: entry.ruleID, result: .done) }
        }
        onEvent(.activity([]))
    }

    // MARK: Helpers

    private func folder(for rule: Rule) throws -> String {
        guard let folder = try store.folders().first(where: { $0.id == rule.folderID }) else {
            throw FileMateError(.invalid, "Choose a folder to watch.")
        }
        return folder.path
    }

    private func items(for rule: Rule, in root: String) -> [String] {
        var result: [String] = []
        func visit(_ directory: String) {
            for name in (try? list(directory)) ?? [] {
                let path = PathTools.join(directory, name)
                result.append(path)
                if rule.includesSubfolders, let item = readable(path), item.isPlainFolder { visit(path) }
            }
        }
        visit(root)
        return result
    }

    private func publishStatus() {
        var statuses: [UUID: FolderStatus] = [:]
        for folder in allFolders { statuses[folder.id] = states[folder.id]?.status ?? .disabled }
        onEvent(.status(statuses, waiting: waiting.count))
    }

    /// Runs something whose failure must not stop the engine, and logs the failure.
    private func attempt(_ task: String, _ body: () throws -> Void) {
        do { try body() } catch {
            store.log(.error, "\(task) failed. \(error.localizedDescription)", date: now())
        }
    }
}
