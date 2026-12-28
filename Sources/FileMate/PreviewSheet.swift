import FileMateCore
import SwiftUI

/// Shows what a rule would do and, for Run Now, applies it and lists what happened.
/// Automation waits for this folder while the sheet is open, so that the list stays true.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: PreviewRequest

    @State private var report: DryRunReport?
    @State private var handled: [ActivityEntry] = []
    @State private var problem: String?
    @State private var showsAll = false
    @State private var progress: Double?
    @State private var summary: RunSummary?
    @State private var run: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(request.isRun ? "Run Now: \(request.rule.name)" : "Dry Run: \(request.rule.name)").font(.title3.bold())
                Text(headline).foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).lineLimit(3)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if summary == nil, progress == nil { ruleState }
            footer
        }
        .padding(20)
        .frame(width: 680, height: 520)
        .interactiveDismissDisabled(progress != nil)
        .task { await prepare() }
        .onDisappear { Task { [engine = model.engine, id = request.id] in await engine.release(id) } }
    }

    private var folderName: String { model.folders.first { $0.id == request.rule.folderID }?.name ?? "The folder" }

    private var headline: String {
        if let problem { return problem }
        if let summary {
            return (summary.wasCancelled ? "Stopped. " : "Finished. ")
                + "\(summary.completed) completed, \(summary.skipped) skipped, \(summary.failed) failed."
        }
        if progress != nil { return "Working…" }
        guard let report else { return "Checking files…" }
        if report.checkedCount == 0 { return "“\(folderName)” has no files to check right now." }
        if report.matchCount == 0 { return "None of the \(report.checkedCount) items in “\(folderName)” match this rule." }
        let count = "\(report.matchCount) of \(report.checkedCount) items in “\(folderName)” match. "
        return count + (request.isRun ? "Check the list, then run the rule." : "This is only a preview. No file has been changed.")
    }

    @ViewBuilder private var content: some View {
        if let summary {
            StepList(entries: summary.steps, emptyText: "No file needed a change.")
        } else if let progress {
            ProgressView(value: progress)
        } else if let report, report.matchCount > 0 || showsAll {
            List(report.files.filter { showsAll || $0.matches }) { FilePreview(file: $0) }.listStyle(.bordered)
        } else if report != nil, !handled.isEmpty {
            // The usual reason for an empty preview: the rule is on and was faster.
            VStack(alignment: .leading, spacing: 6) {
                Text("This rule already handled \(handled.count == 1 ? "1 file" : "\(handled.count) files") in the last 24 hours:")
                StepList(entries: handled, emptyText: "")
            }
        } else if report != nil {
            ContentUnavailableView("Nothing to do", systemImage: "tray", description: Text(
                report?.checkedCount == 0 ? "Put a file into the folder and try again." : "Turn on “Show files that do not match” to see why."))
        } else if problem == nil {
            ProgressView()
        } else {
            Color.clear
        }
    }

    /// Says whether the rule also acts by itself, which a preview alone cannot show.
    @ViewBuilder private var ruleState: some View {
        if let rule = model.rules.first(where: { $0.id == request.rule.id }) {
            HStack {
                StatusDot(color: rule.isEnabled ? .green : .secondary)
                Text(rule.isEnabled
                    ? "This rule is on: it handles new files by itself a few seconds after they arrive. It waits while this window is open."
                    : "This rule is off: files are only changed when you choose Run Now.")
                    .font(.callout).lineLimit(2)
                Spacer()
                Button(rule.isEnabled ? "Turn Off" : "Turn On") { model.setEnabled(!rule.isEnabled, rule) }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
    }

    private var footer: some View {
        HStack {
            if let report, report.checkedCount > 0, summary == nil {
                Toggle("Show files that do not match", isOn: $showsAll).disabled(progress != nil)
            }
            Spacer()
            if progress != nil {
                Button("Stop") { run?.cancel() }
            } else {
                Button(summary == nil && request.isRun ? "Cancel" : "Done", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if request.isRun, summary == nil {
                    let count = report?.matchCount ?? 0
                    Button(count == 1 ? "Run on 1 File" : "Run on \(count) Files") { start() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(count == 0)
                }
            }
        }
    }

    private func prepare() async {
        if let folder = request.rule.folderID { await model.engine.hold(folder, for: request.id) }
        if Task.isCancelled { return await model.engine.release(request.id) }
        do {
            let result = try await model.engine.dryRun(request.rule)
            handled = model.recentlyHandled(by: request.rule.id)
            report = result
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func start() {
        progress = 0
        run = Task {
            do {
                summary = try await model.engine.runNow(request.rule) { done, total in
                    guard done.isMultiple(of: 10) || done == total else { return }
                    Task { @MainActor in if progress != nil { progress = Double(done) / Double(max(1, total)) } }
                }
            } catch { problem = error.localizedDescription }
            progress = nil
        }
    }
}

/// What was done to each file, with the reason when something was skipped or failed.
private struct StepList: View {
    let entries: [ActivityEntry]
    let emptyText: String

    var body: some View {
        List(entries) { entry in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: entry.symbol).foregroundStyle(entry.color).accessibilityLabel(entry.status.rawValue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.fileName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(entry.outcomeText).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                }
                Spacer()
                Text(entry.date, format: .dateTime.hour().minute()).font(.callout).foregroundStyle(.secondary)
            }
        }
        .listStyle(.bordered)
        .overlay { if entries.isEmpty { Text(emptyText).foregroundStyle(.secondary) } }
    }
}

private struct FilePreview: View {
    let file: DryRunFile

    var body: some View {
        DisclosureGroup {
            ForEach(file.conditions) { result in
                Label(result.condition.summary, systemImage: result.passed ? "checkmark" : "xmark")
                    .foregroundStyle(result.passed ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .font(.callout)
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Image(systemName: file.matches ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(file.matches ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                        .accessibilityLabel(file.matches ? "Matches" : "Does not match")
                    Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                }
                ForEach(file.steps) { step in
                    Text("Would \(step.text.prefix(1).lowercased() + step.text.dropFirst())")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    if let warning = step.warning {
                        Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}
