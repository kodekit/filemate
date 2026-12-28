import AppKit
import FileMateCore
import Observation
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case rules, activity, logs, settings
    case folder(UUID)
}

/// What the preview sheet shows.
struct PreviewRequest: Identifiable {
    let id = UUID()
    let rule: Rule
    /// True for Run Now, which offers to apply the result.
    let isRun: Bool
}

/// The state behind the window and the menu bar. File work happens in the engine, never here.
@MainActor @Observable
final class AppModel {
    private(set) var folders: [WatchedFolder] = []
    private(set) var rules: [Rule] = []
    private(set) var statuses: [UUID: FolderStatus] = [:]
    private(set) var waitingCount = 0
    private(set) var activity: [ActivityEntry] = []
    private(set) var logs: [LogEntry] = []
    private(set) var preferences: Preferences

    // Navigation
    private(set) var selection: SidebarItem
    private var backStack: [SidebarItem] = []
    private var forwardStack: [SidebarItem] = []

    // Rule editor
    private(set) var selectedRuleID: UUID?
    var draft: Rule?
    /// Something that would discard unsaved changes, waiting for the user's answer.
    var pendingDiscard: (() -> Void)?
    var asksAboutReplacing = false
    var ruleToDelete: Rule?
    var previewRequest: PreviewRequest?
    var folderToRemove: WatchedFolder?
    /// A folder that macOS keeps FileMate out of, waiting for the user's answer.
    var blockedPath: String?

    // Activity
    var activityStatus: ActivityStatus? { didSet { loadActivity() } }
    var activityRuleID: UUID? { didSet { loadActivity() } }
    var activitySearch = "" { didSet { loadActivity() } }
    private(set) var recentFailures: [ActivityEntry] = []
    private(set) var hasUnseenFailures = false

    var message: String?

    let engine: AutomationEngine
    private let store: Store
    private let events: AsyncStream<EngineEvent>
    private let notifier = Notifier()
    private var tasks: [Task<Void, Never>] = []

    // MARK: Start

    static let shared = launch()

    /// Opens the data in Application Support. "-DataDirectory <path>" uses another place, which
    /// helps to try things out during development without touching real rules.
    private static func launch() -> AppModel {
        let support = URL.applicationSupportDirectory.appending(path: "FileMate").path(percentEncoded: false)
        let directory = UserDefaults.standard.string(forKey: "DataDirectory") ?? support
        do {
            return AppModel(store: try Store(directory: directory))
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "FileMate could not open its data"
            alert.informativeText = "\(error.localizedDescription)\n\nThe data is in \(directory)."
            alert.addButton(withTitle: "Quit")
            alert.runModal()
            exit(1)
        }
    }

    init(store: Store) {
        self.store = store
        preferences = store.preferences
        let (stream, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
        events = stream
        engine = AutomationEngine(store: store, platform: MacPlatform(), watcher: FSEventsWatcher(), onEvent: { continuation.yield($0) })
        selection = switch UserDefaults.standard.string(forKey: "section") {
        case "activity": .activity
        case "logs": .logs
        case "settings": .settings
        default: .rules
        }
        reloadLists()
        loadActivity()
        select(rules.first)
    }

    func start() {
        tasks.append(Task { [weak self, events] in
            for await event in events { self?.receive(event) }
        })
        // Folders and destinations on a disk come and go with it.
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            tasks.append(Task { [engine] in
                for await _ in NSWorkspace.shared.notificationCenter.notifications(named: name).map({ _ in () }) {
                    await engine.environmentChanged()
                }
            })
        }
        Task { [engine] in await engine.start() }
    }

    private func receive(_ event: EngineEvent) {
        switch event {
        case .status(let new, let waiting):
            if statuses != new { statuses = new }
            if waitingCount != waiting { waitingCount = waiting }
        case .activity(let entries):
            loadActivity()
            if entries.contains(where: { $0.status == .failed }) { hasUnseenFailures = true }
            notifier.report(entries, preferences)
        }
    }

    private func reloadLists() {
        attempt {
            folders = try store.folders()
            rules = try store.rules()
        }
    }

    func loadActivity() {
        attempt {
            activity = try store.activity(status: activityStatus, ruleID: activityRuleID, search: activitySearch)
            recentFailures = try store.activity(status: .failed, limit: 8)
            logs = try store.logs()
        }
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { message = error.localizedDescription }
    }

    private func applyChanges() {
        reloadLists()
        Task { [engine] in await engine.reload() }
    }

    // MARK: Status

    var statusLine: String {
        if preferences.isPaused { return "Automation paused" }
        if waitingCount > 0 { return waitingCount == 1 ? "1 file waiting" : "\(waitingCount) files waiting" }
        return "Automation on"
    }

    var watchedCount: Int { statuses.values.count { $0 == .watching } }
    var hasFolderProblem: Bool { statuses.values.contains { $0 == .denied || $0 == .unavailable } }

    func status(of folder: WatchedFolder) -> FolderStatus { statuses[folder.id] ?? (folder.isEnabled ? .watching : .disabled) }
    func ruleCount(of folder: WatchedFolder) -> Int { rules.count { $0.folderID == folder.id } }

    func togglePause() {
        preferences.isPaused.toggle()
        Task { [engine, paused = preferences.isPaused] in await engine.setPaused(paused) }
    }

    func update(_ change: (inout Preferences) -> Void) {
        let old = preferences
        change(&preferences)
        store.preferences = preferences
        if (preferences.notifiesOnFailure && !old.notifiesOnFailure) || (preferences.notifiesOnSuccess && !old.notifiesOnSuccess) {
            notifier.requestPermission()
        }
        Task { [engine] in await engine.reload() }
    }

    func pruneActivity() {
        attempt { try store.prune() }
        loadActivity()
    }

    // MARK: Navigation

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func go(to item: SidebarItem) {
        guard item != selection else { return }
        guarded { [self] in
            backStack.append(selection)
            forwardStack = []
            show(item)
        }
    }

    func goBack() {
        guarded { [self] in
            guard let item = backStack.popLast() else { return }
            forwardStack.append(selection)
            show(item)
        }
    }

    func goForward() {
        guarded { [self] in
            guard let item = forwardStack.popLast() else { return }
            backStack.append(selection)
            show(item)
        }
    }

    private func show(_ item: SidebarItem) {
        selection = item
        if case .folder = item, !visibleRules.contains(where: { $0.id == selectedRuleID }) { select(visibleRules.first) }
        if item == .activity { hasUnseenFailures = false }
        if item == .logs || item == .activity { loadActivity() }
    }

    func markFailuresSeen() { hasUnseenFailures = false }

    // MARK: Rules

    /// All rules, or only those of the folder that is selected in the sidebar.
    var visibleRules: [Rule] {
        guard case .folder(let id) = selection else { return rules }
        return rules.filter { $0.folderID == id }
    }

    var savedRule: Rule? { rules.first { $0.id == draft?.id } }
    var isDirty: Bool { draft != nil && draft != savedRule }

    var draftIssues: [RuleIssue] {
        guard let draft else { return [] }
        return RuleValidator.issues(in: draft, folders: folders, otherRules: rules)
    }

    /// Runs `action` now, or asks first when it would discard changes.
    private func guarded(_ action: @escaping () -> Void) {
        if isDirty { pendingDiscard = action } else { action() }
    }

    func discardAndContinue() {
        let action = pendingDiscard
        pendingDiscard = nil
        draft = savedRule
        selectedRuleID = draft?.id
        action?()
    }

    func select(id: UUID?) {
        guard id != selectedRuleID else { return }
        guarded { [self] in select(rules.first { $0.id == id }) }
    }

    private func select(_ rule: Rule?) {
        selectedRuleID = rule?.id
        draft = rule
    }

    func addRule(_ template: RuleTemplate? = nil) {
        guarded { [self] in
            if selection == .activity || selection == .logs || selection == .settings { show(.rules) }
            var folder = folders.first
            if case .folder(let id) = selection { folder = folders.first { $0.id == id } }
            if let template {
                let wanted = "/" + template.suggestedFolder
                folder = folders.first { $0.path.hasSuffix(wanted) } ?? folder
                draft = template.makeRule(folder: folder)
            } else {
                // Off, so that a rule can be tried with Dry Run before it touches anything.
                draft = Rule(folderID: folder?.id, name: "New Rule", isEnabled: false, conditions: [Condition(.fileExtension, text: "")], actions: [RuleAction(.move)])
            }
            selectedRuleID = nil
        }
    }

    func requestSave() {
        guard let draft else { return }
        if let problem = draftIssues.first(where: { $0.severity == .error }) { return message = problem.message }
        let replaces = { (rule: Rule?) in rule?.actions.contains { $0.type.canConflict && $0.conflictPolicy == .replace } ?? false }
        if replaces(draft), !replaces(savedRule) { asksAboutReplacing = true } else { save() }
    }

    func save() {
        guard var rule = draft else { return }
        rule.name = rule.name.trimmingCharacters(in: .whitespaces)
        for index in rule.actions.indices {
            rule.actions[index].tags = rule.actions[index].tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        attempt {
            try store.save(rule)
            applyChanges()
            select(rule)
            if rule.isEnabled { notifier.requestPermission() }
            checkAccess(rule.actions.filter { $0.type.usesDestination }.map(\.destination))
        }
    }

    /// The switch in the editor. It takes effect at once, like the one in the list. Turning a changed
    /// rule on also saves it, so that the version on the screen is the one that runs. A rule that was
    /// never saved only keeps the choice for later.
    func setDraftEnabled(_ isEnabled: Bool) {
        guard let savedRule else { draft?.isEnabled = isEnabled; return }
        guard isEnabled, isDirty else { return setEnabled(isEnabled, savedRule) }
        if let problem = draftIssues.first(where: { $0.severity == .error }) { return message = problem.message }
        draft?.isEnabled = true
        requestSave()
    }

    func revert() {
        select(savedRule ?? visibleRules.first)
    }

    func setEnabled(_ isEnabled: Bool, _ rule: Rule) {
        var changed = rule
        changed.isEnabled = isEnabled
        if isEnabled, let problem = RuleValidator.issues(in: changed, folders: folders).first(where: { $0.severity == .error }) {
            message = "“\(rule.name)” cannot be turned on yet. \(problem.message)"
            return
        }
        attempt {
            try store.save(changed)
            if draft?.id == rule.id { draft?.isEnabled = isEnabled }
            applyChanges()
            if isEnabled { notifier.requestPermission() }
        }
    }

    func duplicate(_ rule: Rule) {
        guarded { [self] in
            attempt {
                let copy = rule.duplicated()
                try store.save(copy)
                applyChanges()
                select(copy)
            }
        }
    }

    func delete(_ rule: Rule) {
        attempt {
            try store.deleteRule(rule.id)
            applyChanges()
            if draft?.id == rule.id { select(visibleRules.first) }
        }
    }

    /// Moves rules within the visible list and keeps the hidden ones where they are.
    func moveRules(from source: IndexSet, to target: Int) {
        var visible = visibleRules.map(\.id)
        let moving = source.map { visible[$0] }
        let insertion = target - source.count { $0 < target }
        visible.removeAll { moving.contains($0) }
        visible.insert(contentsOf: moving, at: insertion)
        var next = visible.makeIterator()
        let shown = Set(visible)
        let order = rules.map { shown.contains($0.id) ? next.next()! : $0.id }
        attempt {
            try store.setRuleOrder(order)
            applyChanges()
        }
    }

    func preview(isRun: Bool) {
        guard let draft else { return }
        if isRun, isDirty { return message = "Save the rule first. Dry Run also works with unsaved changes." }
        if let problem = draftIssues.first(where: { $0.severity == .error }) { return message = problem.message }
        previewRequest = PreviewRequest(rule: draft, isRun: isRun)
    }

    /// The last step on each file that the rule handled in the last day, newest first.
    func recentlyHandled(by rule: UUID) -> [ActivityEntry] {
        var seen: Set<UUID> = []
        let entries = (try? store.activity(status: .successful, ruleID: rule, limit: 200)) ?? []
        return entries.filter { !$0.isUndone && $0.date > Date(timeIntervalSinceNow: -86_400) && seen.insert($0.runID).inserted }
    }

    // MARK: Folders

    func chooseFolder() {
        guard let path = FolderPanel.choose(prompt: "Watch", message: "Choose a folder for FileMate to watch.") else { return }
        addFolder(path)
    }

    @discardableResult
    func addFolder(_ path: String) -> Bool {
        let real = PathTools.canonical(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real, isDirectory: &isDirectory), isDirectory.boolValue else {
            message = "“\(PathTools.name(of: path))” is not a folder."
            return false
        }
        if let problem = RuleValidator.folderProblem(real, existing: folders) {
            message = problem
            return false
        }
        attempt {
            let folder = WatchedFolder(path: real)
            try store.save(folder)
            applyChanges()
            if draft != nil, draft?.folderID == nil { draft?.folderID = folder.id }
            checkAccess([folder.path])
        }
        return true
    }

    // MARK: Folder access

    var blockedFolders: [WatchedFolder] { folders.filter { status(of: $0) == .denied } }

    /// Lets macOS ask for permission now, while the user knows why, and explains what to do if it was refused.
    private func checkAccess(_ paths: [String]) {
        Task {
            for path in paths where await !Self.isReadable(path) {
                blockedPath = path
                return
            }
        }
    }

    private static func isReadable(_ path: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: PathTools.isReadable(path)) }
        }
    }

    /// Asks for a folder with the system's own panel. Choosing it there gives FileMate access, even
    /// if an earlier request was refused. The panel waits until the alert that led here has closed.
    func requestAccess(to path: String) {
        RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { self.showAccessPanel(for: path) } }
    }

    private func showAccessPanel(for path: String) {
        let name = PathTools.name(of: path)
        guard let chosen = FolderPanel.choose(prompt: "Allow Access", message: "Select “\(name)” and click Allow Access.", start: path) else { return }
        guard PathTools.isSameOrInside(path, PathTools.canonical(chosen)) else {
            return message = "That is a different folder. Please select “\(name)”."
        }
        Task {
            if await Self.isReadable(path) {
                await engine.environmentChanged()
            } else {
                message = "macOS still blocks “\(name)”. Turn on FileMate under Files & Folders or Full Disk Access in System Settings > Privacy & Security, then open FileMate again."
                PrivacySettings.open()
            }
        }
    }

    /// Usual folders that are not watched yet.
    var folderSuggestions: [String] {
        ["Downloads", "Desktop", "Documents", "Pictures", "Movies"].map { PathTools.canonical(PathTools.join(NSHomeDirectory(), $0)) }
            .filter { path in !folders.contains { PathTools.isSame($0.path, path) } }
    }

    func setEnabled(_ isEnabled: Bool, _ folder: WatchedFolder) {
        var changed = folder
        changed.isEnabled = isEnabled
        attempt {
            try store.save(changed)
            applyChanges()
        }
    }

    func relocate(_ folder: WatchedFolder) {
        guard let path = FolderPanel.choose(prompt: "Use This Folder", message: "Choose the new place of “\(folder.name)”.") else { return }
        let real = PathTools.canonical(path)
        if let problem = RuleValidator.folderProblem(real, existing: folders) { return message = problem }
        var changed = folder
        changed.path = real
        attempt {
            try store.save(changed)
            applyChanges()
        }
    }

    func remove(_ folder: WatchedFolder) {
        attempt {
            try store.deleteFolder(folder.id)
            if selection == .folder(folder.id) { selection = .rules }
            backStack.removeAll { $0 == .folder(folder.id) }
            forwardStack.removeAll { $0 == .folder(folder.id) }
            let wasClean = !isDirty
            applyChanges()
            if wasClean { draft = savedRule } else if draft?.folderID == folder.id { draft?.folderID = nil }
        }
    }

    // MARK: Activity

    func undo(_ entry: ActivityEntry) { command { try await $0.undo(entry.id) } }
    func undoRun(_ entry: ActivityEntry) { command { try await $0.undoRun(entry.runID) } }
    func retry(_ entry: ActivityEntry) { command { try await $0.retry(entry.id) } }

    private func command(_ body: @escaping @Sendable (AutomationEngine) async throws -> Void) {
        Task {
            do { try await body(engine) } catch { message = error.localizedDescription }
            loadActivity()
        }
    }

    func clearActivity() {
        attempt { try store.clearActivity() }
        loadActivity()
    }

    func clearLogs() {
        attempt { try store.clearLogs() }
        loadActivity()
    }

    func reveal(_ entry: ActivityEntry) {
        let places = [entry.isUndone ? nil : entry.resultPath, entry.originalPath].compactMap { $0 }
        if let path = places.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            reveal(path)
        } else if let folder = places.map(PathTools.parent).first(where: { FileManager.default.fileExists(atPath: $0) }) {
            NSWorkspace.shared.open(URL(filePath: folder))
        } else {
            message = "“\(entry.fileName)” is no longer available."
        }
    }

    func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }

    // MARK: Import and export

    func exportRules() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "FileMate Rules.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt { try RuleExchange.export(folders: folders, rules: rules).write(to: url, options: .atomic) }
    }

    func importRules() {
        guarded { [self] in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            panel.message = "Imported rules start switched off, so that you can review them first."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            attempt {
                let file = try RuleExchange.import(Data(contentsOf: url), existing: folders)
                for folder in file.folders { try store.save(folder) }
                for rule in file.rules { try store.save(rule) }
                applyChanges()
                show(.rules)
                select(file.rules.first ?? rules.first)
            }
        }
    }
}

enum FolderPanel {
    /// "-FolderPanelAnswer <path>" answers without showing the panel, which hosted test Macs cannot open.
    @MainActor
    static func choose(prompt: String, message: String, start: String? = nil) -> String? {
        if let answer = UserDefaults.standard.string(forKey: "FolderPanelAnswer") { return answer }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        if let start, !start.isEmpty { panel.directoryURL = URL(filePath: start) }
        return panel.runModal() == .OK ? panel.url?.path(percentEncoded: false) : nil
    }
}
