import FileMateCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var startsAtLogin = LoginItem.isEnabled
    @State private var needsApproval = LoginItem.needsApproval

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { startsAtLogin }, set: { setLogin($0) }))
                if needsApproval {
                    LabeledContent("macOS needs your approval for this") {
                        Button("Open Login Items…") { LoginItem.openSettings() }
                    }
                }
                Toggle("Pause automation", isOn: Binding(get: { model.preferences.isPaused }, set: { _ in model.togglePause() }))
            }
            Section("Notifications") {
                Toggle("When something fails", isOn: binding(\.notifiesOnFailure))
                Toggle("When files were handled", isOn: binding(\.notifiesOnSuccess))
            }
            Section {
                Picker("Wait until a file has not changed for", selection: binding(\.settleSeconds)) {
                    ForEach([2, 3, 5, 10, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                ForEach(model.folders) { folder in
                    LabeledContent {
                        if model.status(of: folder) == .denied { Button("Allow Access…") { model.requestAccess(to: folder.path) } }
                        Toggle("Watch \(folder.name)", isOn: Binding(get: { folder.isEnabled }, set: { model.setEnabled($0, folder) })).labelsHidden()
                    } label: {
                        Text(PathTools.abbreviated(folder.path))
                        Text(model.status(of: folder).title)
                    }
                }
                LabeledContent {
                    Button("Files & Folders…") { PrivacySettings.open() }
                    Button("Full Disk Access…") { PrivacySettings.open(fullDiskAccess: true) }
                } label: {
                    Text("Folder access")
                    Text("macOS asks once for each protected folder. Full Disk Access is optional and covers all of them.")
                }
            } header: { Text("Monitoring") } footer: {
                Text("A folder that you turn off and on again starts fresh: files that arrived in between are left alone.")
            }
            Section {
                Picker("Keep activity and logs for", selection: Binding(
                    get: { model.preferences.retentionDays },
                    set: { days in
                        model.update { $0.retentionDays = days }
                        model.pruneActivity()
                    }
                )) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                }
            } header: { Text("History") } footer: {
                Text("Rules and history stay on this Mac. FileMate has no account and makes no network connections.")
            }
        }
        .formStyle(.grouped)
    }

    private func binding<T>(_ path: WritableKeyPath<Preferences, T> & Sendable) -> Binding<T> {
        Binding(get: { model.preferences[keyPath: path] }, set: { value in model.update { $0[keyPath: path] = value } })
    }

    private func setLogin(_ enabled: Bool) {
        do { try LoginItem.set(enabled) } catch { model.message = "Launch at login could not be changed. \(error.localizedDescription)" }
        startsAtLogin = LoginItem.isEnabled
        needsApproval = LoginItem.needsApproval
    }
}

extension LoginItem {
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
