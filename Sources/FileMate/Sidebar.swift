import FileMateCore
import SwiftUI

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            list
            StatusCard()
        }
        .dropDestination(for: URL.self) { urls, _ in
            for url in urls { model.addFolder(url.path(percentEncoded: false)) }
        }
    }

    private var list: some View {
        List(selection: Binding(get: { model.selection }, set: { if let item = $0 { model.go(to: item) } })) {
            Section {
                Label("Rules", systemImage: "square.3.layers.3d").badge(model.rules.count).tag(SidebarItem.rules)
                Label("Activity", systemImage: "waveform.path.ecg").tag(SidebarItem.activity)
                Label("Logs", systemImage: "clock").tag(SidebarItem.logs)
                Label("Settings", systemImage: "gearshape").tag(SidebarItem.settings)
            } header: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("FileMate").font(.title3.bold()).foregroundStyle(.primary)
                    Text("File Automation").font(.callout).foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }
            Section {
                ForEach(model.folders) { FolderRow(folder: $0).tag(SidebarItem.folder($0.id)) }
                if model.folders.isEmpty {
                    Text("Add a folder, or drop one here.").font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Watched Folders")
                    Spacer()
                    AddFolderMenu()
                }
            }
        }
        .listStyle(.sidebar)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

private struct AddFolderMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.folderSuggestions, id: \.self) { path in
                Button(PathTools.name(of: path)) { model.addFolder(path) }
            }
            if !model.folderSuggestions.isEmpty { Divider() }
            Button("Other Folder…") { model.chooseFolder() }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Add a watched folder")
        .help("Add a watched folder")
    }
}

private struct FolderRow: View {
    @Environment(AppModel.self) private var model
    let folder: WatchedFolder

    var body: some View {
        let status = model.status(of: folder)
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.name).lineLimit(1)
                if status == .denied || status == .unavailable {
                    Text(status == .denied ? "No access" : "Not available").font(.caption).foregroundStyle(.orange)
                }
            }
        } icon: {
            Image(systemName: status == .denied || status == .unavailable ? "exclamationmark.triangle" : "folder")
        }
        .badge(model.ruleCount(of: folder))
        .opacity(folder.isEnabled ? 1 : 0.5)
        .help("\(PathTools.abbreviated(folder.path))\n\(status.title)")
        .contextMenu {
            Button(folder.isEnabled ? "Turn Off" : "Turn On") { model.setEnabled(!folder.isEnabled, folder) }
            Button("Show in Finder") { model.reveal(folder.path) }
            Button("Change Location…") { model.relocate(folder) }
            if status == .denied { Button("Allow Access…") { model.requestAccess(to: folder.path) } }
            Divider()
            Button("Remove…", role: .destructive) { model.folderToRemove = folder }
        }
    }
}

private struct StatusCard: View {
    @Environment(AppModel.self) private var model

    private var activeRules: Int { model.rules.count { $0.isEnabled } }

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(color: model.preferences.isPaused || model.hasFolderProblem ? .orange : .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.watchedCount == 1 ? "Watching 1 folder" : "Watching \(model.watchedCount) folders").fontWeight(.medium)
                Text("\(activeRules == 1 ? "1 active rule" : "\(activeRules) active rules"), \(model.preferences.isPaused ? "paused" : model.waitingCount > 0 ? "\(model.waitingCount) waiting" : "ready")")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        .padding(10)
        .accessibilityElement(children: .combine)
    }
}

enum PrivacySettings {
    @MainActor static func open(fullDiskAccess: Bool = false) {
        let pane = fullDiskAccess ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}
