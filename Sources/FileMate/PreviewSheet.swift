import FileMateCore
import SwiftUI

/// Shows what a rule would do and, for Run Now, applies it.
struct PreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: PreviewRequest

    @State private var report: DryRunReport?
    @State private var problem: String?
    @State private var showsAll = false
    @State private var progress: Double?
    @State private var summary: RunSummary?
    @State private var run: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.isRun ? "Run “\(request.rule.name)”" : "Dry Run of “\(request.rule.name)”").font(.title3.bold())
            Text(headline).foregroundStyle(.secondary)
            content
            HStack {
                if report != nil, summary == nil { Toggle("Show files that do not match", isOn: $showsAll).disabled(progress != nil) }
                Spacer()
                if progress != nil {
                    Button("Stop") { run?.cancel() }
                } else {
                    Button(summary == nil && request.isRun ? "Cancel" : "Done", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    if request.isRun, summary == nil {
                        Button(report?.matchCount == 1 ? "Run on 1 File" : "Run on \(report?.matchCount ?? 0) Files") { start() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled((report?.matchCount ?? 0) == 0)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
        .interactiveDismissDisabled(progress != nil)
        .task {
            do { report = try await model.engine.dryRun(request.rule) } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }

    private var headline: String {
        if let problem { return problem }
        if let summary {
            return (summary.wasCancelled ? "Stopped. " : "") + "\(summary.completed) completed, \(summary.skipped) skipped, \(summary.failed) failed."
        }
        if progress != nil { return "Working…" }
        guard let report else { return "Checking files…" }
        return "Matching: \(report.matchCount) of \(report.checkedCount). Nothing has been changed."
    }

    @ViewBuilder private var content: some View {
        if summary != nil {
            ContentUnavailableView("Finished", systemImage: "checkmark.circle", description: Text("Activity lists every step, and most of them can be undone there."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let progress {
            ProgressView(value: progress).frame(maxHeight: .infinity)
        } else if let report {
            List(report.files.filter { showsAll || $0.matches }) { FilePreview(file: $0) }
                .listStyle(.bordered)
                .overlay {
                    if report.matchCount == 0, !showsAll {
                        ContentUnavailableView("No matching files", systemImage: "doc.questionmark", description: Text("Turn on “Show files that do not match” to see why."))
                    }
                }
        } else if problem == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Spacer()
        }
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
                    Text(step.text).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    if let warning = step.warning {
                        Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
        }
    }
}
