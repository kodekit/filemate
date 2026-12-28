import FileMateCore
import Foundation
import ServiceManagement
import UserNotifications

/// Sends at most one notification every few seconds, however many files are processed.
@MainActor
final class Notifier {
    private var completed: [ActivityEntry] = []
    private var failed: [ActivityEntry] = []
    private var pending: Task<Void, Never>?

    /// The notification center only exists for a real app bundle, not for a bare binary.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    /// macOS asks the user only once, no matter how often this is called.
    func requestPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func report(_ entries: [ActivityEntry], _ preferences: Preferences) {
        if preferences.notifiesOnSuccess { completed += entries.filter { $0.status == .successful } }
        if preferences.notifiesOnFailure { failed += entries.filter { $0.status == .failed } }
        guard pending == nil, !(completed.isEmpty && failed.isEmpty) else { return }
        pending = Task {
            try? await Task.sleep(for: .seconds(3))
            send()
            pending = nil
        }
    }

    private func send() {
        if let first = failed.first {
            post(title: failed.count == 1 ? "“\(first.fileName)” needs attention" : "\(failed.count) files need attention",
                 body: failed.count == 1 ? first.message : "Open Activity in FileMate to see what happened.")
        }
        let files = Set(completed.map(\.runID)).count
        if let first = completed.first {
            post(title: files == 1 ? "1 file handled" : "\(files) files handled", body: files == 1 ? "\(first.ruleName): \(first.fileName)" : "FileMate finished its work.")
        }
        completed = []
        failed = []
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// "Launch at Login" through the system's own list, which the user can also see in System Settings.
@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
