import FileMateCore
import SwiftUI

struct MainWindow: View {
    static let id = "main"
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var showsAlerts = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 300)
        } detail: {
            detail
                .toolbar { toolbar }
        }
        .navigationTitle("")
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            AppDelegate.openWindow = {
                openWindow(id: Self.id)
                NSApp.activate()
            }
        }
        // Without a window, FileMate lives in the menu bar only.
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
        .alert("FileMate", isPresented: isPresent($model.message), presenting: model.message) { _ in
            Button("OK") {}
        } message: { Text($0) }
        .confirmationDialog("Discard the changes to this rule?", isPresented: isPresent($model.pendingDiscard)) {
            Button("Discard Changes", role: .destructive) { model.discardAndContinue() }
            Button("Keep Editing", role: .cancel) {}
        } message: { Text("The rule has changes that are not saved.") }
        .confirmationDialog("Let this rule replace existing files?", isPresented: $model.asksAboutReplacing) {
            Button("Save and Allow Replacing") { model.save() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("When a file with the same name exists, it goes to the Trash and the new one takes its place.") }
        .confirmationDialog("Delete “\(model.ruleToDelete?.name ?? "")”?", isPresented: isPresent($model.ruleToDelete), presenting: model.ruleToDelete) { rule in
            Button("Delete Rule", role: .destructive) { model.delete(rule) }
        } message: { _ in Text("Your files and the activity list stay as they are.") }
        .confirmationDialog("Stop watching “\(model.folderToRemove?.name ?? "")”?", isPresented: isPresent($model.folderToRemove), presenting: model.folderToRemove) { folder in
            Button("Remove Folder", role: .destructive) { model.remove(folder) }
        } message: { _ in Text("The folder and its files stay on your Mac. Its rules are switched off until you choose another folder for them.") }
        .sheet(item: $model.previewRequest) { PreviewSheet(request: $0) }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .rules, .folder:
            HSplitView {
                RuleList().frame(minWidth: 280, idealWidth: 340, maxWidth: 440)
                RuleEditor().frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            }
        case .activity: ActivityView()
        case .logs: LogsView()
        case .settings: SettingsView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { model.goBack() }.disabled(!model.canGoBack)
            Button("Forward", systemImage: "chevron.right") { model.goForward() }.disabled(!model.canGoForward)
        }
        ToolbarItem(placement: .navigation) {
            Button { model.togglePause() } label: {
                HStack(spacing: 6) {
                    StatusDot(color: model.preferences.isPaused ? .orange : .green)
                    Text(model.preferences.isPaused ? "Automation Paused" : "Automation On")
                }
                .padding(.horizontal, 4)
            }
            .help(model.preferences.isPaused ? "Resume all rules" : "Pause all rules")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            AddRuleMenu()
            Button("Run Now", systemImage: "play") { model.preview(isRun: true) }
                .disabled(model.draft == nil)
                .help("Run the selected rule on the files that are in its folder now")
            Button("Problems", systemImage: model.hasUnseenFailures ? "bell.badge" : "bell") {
                showsAlerts = true
                model.markFailuresSeen()
            }
            .help("Recent problems")
            .popover(isPresented: $showsAlerts, arrowEdge: .bottom) { ProblemList(isShown: $showsAlerts) }
            Menu("More", systemImage: "ellipsis") {
                Button("Dry Run…") { model.preview(isRun: false) }.disabled(model.draft == nil)
                Divider()
                Button("Import Rules…") { model.importRules() }
                Button("Export Rules…") { model.exportRules() }.disabled(model.rules.isEmpty)
            }
            .menuIndicator(.hidden)
        }
    }
}

struct AddRuleMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Add Rule", systemImage: "plus") {
            Section("Start from an example") {
                ForEach(RuleTemplate.allCases) { template in
                    Button(template.title) { model.addRule(template) }
                }
            }
        } primaryAction: { model.addRule() }
        .menuIndicator(.hidden)
        .help("Add a rule. Hold for examples.")
    }
}

private struct ProblemList: View {
    @Environment(AppModel.self) private var model
    @Binding var isShown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent problems").font(.headline)
            if model.recentFailures.isEmpty {
                Text("Nothing needs your attention.").foregroundStyle(.secondary)
            }
            ForEach(model.recentFailures) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.fileName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(entry.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Button("Show Activity") {
                isShown = false
                model.activityStatus = model.recentFailures.isEmpty ? nil : .failed
                model.go(to: .activity)
            }
        }
        .padding()
        .frame(width: 340, alignment: .leading)
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

/// Turns "is there a value" into the switch that alerts and dialogs need.
@MainActor
func isPresent<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}
