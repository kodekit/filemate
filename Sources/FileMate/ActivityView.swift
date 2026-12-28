import FileMateCore
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?
    @State private var asksToClear = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack {
                Text("Activity").font(.title2.bold())
                Spacer()
                Picker("Result", selection: $model.activityStatus) {
                    Text("All results").tag(ActivityStatus?.none)
                    ForEach(ActivityStatus.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize()
                Picker("Rule", selection: $model.activityRuleID) {
                    Text("All rules").tag(UUID?.none)
                    ForEach(model.rules) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden().fixedSize()
                TextField("Search", text: $model.activitySearch, prompt: Text("Search files")).textFieldStyle(.roundedBorder).frame(width: 170)
                Button("Clear…") { asksToClear = true }.disabled(model.activity.isEmpty)
            }
            .padding(16)
            List(model.activity, selection: $selection) { ActivityRow(entry: $0) }
                .listStyle(.inset)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let entry = entry(ids) { ActivityActions(entry: entry) }
                } primaryAction: { ids in
                    if let entry = entry(ids) { model.reveal(entry) }
                }
                .overlay {
                    if model.activity.isEmpty {
                        ContentUnavailableView("No activity", systemImage: "waveform.path.ecg", description: Text("Everything that FileMate does appears here."))
                    }
                }
        }
        .confirmationDialog("Clear all activity?", isPresented: $asksToClear) {
            Button("Clear Activity", role: .destructive) { model.clearActivity() }
        } message: { Text("Steps that are cleared cannot be undone from FileMate anymore. Your files stay as they are.") }
    }

    private func entry(_ ids: Set<UUID>) -> ActivityEntry? { model.activity.first { ids.contains($0.id) } }
}

private struct ActivityRow: View {
    @Environment(AppModel.self) private var model
    let entry: ActivityEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color).font(.title3).frame(width: 24)
                .accessibilityLabel(entry.isUndone ? "Undone" : entry.status.rawValue)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.fileName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.date, format: .dateTime.day().month().hour().minute()).monospacedDigit()
                Text(entry.ruleName).lineLimit(1)
            }
            .font(.callout).foregroundStyle(.secondary)
            Menu("Actions", systemImage: "ellipsis") { ActivityActions(entry: entry) }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.vertical, 5)
        .help(entry.originalPath)
    }

    private var details: String {
        if entry.isUndone { return "\(entry.action.title), undone" }
        if !entry.message.isEmpty { return "\(entry.action.title): \(entry.message)" }
        guard let result = entry.resultPath else { return entry.action.title }
        return switch entry.action {
        case .move, .copy: "\(entry.action.title) to \(PathTools.abbreviated(result))"
        case .rename, .compress: "\(entry.action.title) to \(PathTools.name(of: result))"
        case .addTags, .removeTags: "\(entry.action.title), now \(entry.operation?.newTags?.joined(separator: ", ") ?? "none")"
        case .trash: "Moved to Trash"
        }
    }

    private var symbol: String {
        if entry.isUndone { return "arrow.uturn.backward.circle" }
        return switch entry.status {
        case .successful: "checkmark.circle.fill"
        case .skipped: "minus.circle"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    private var color: Color {
        if entry.isUndone { return .secondary }
        return switch entry.status {
        case .successful: .green
        case .skipped: .secondary
        case .failed: .red
        }
    }
}

private struct ActivityActions: View {
    @Environment(AppModel.self) private var model
    let entry: ActivityEntry

    var body: some View {
        Button("Show in Finder") { model.reveal(entry) }
        if entry.canUndo {
            Button("Undo This Step") { model.undo(entry) }
            Button("Undo All Steps for This File") { model.undoRun(entry) }
        }
        if entry.status == .failed { Button("Try Again") { model.retry(entry) } }
    }
}

struct LogsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Logs").font(.title2.bold())
                Spacer()
                Button("Clear") { model.clearLogs() }.disabled(model.logs.isEmpty)
            }
            .padding(16)
            List(model.logs) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: entry.level == .info ? "info.circle" : "exclamationmark.triangle")
                        .foregroundStyle(entry.level == .error ? .red : entry.level == .warning ? .orange : .secondary)
                        .accessibilityLabel(entry.level.rawValue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.message)
                        if !entry.context.isEmpty { Text(PathTools.abbreviated(entry.context)).font(.callout).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                    Spacer()
                    Text(entry.date, format: .dateTime.day().month().hour().minute().second()).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            }
            .listStyle(.inset)
            .overlay {
                if model.logs.isEmpty { ContentUnavailableView("No log entries", systemImage: "clock", description: Text("Problems with folders and rules appear here.")) }
            }
        }
    }
}
