import FileMateCore
import SwiftUI

struct RuleList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.bold()).lineLimit(1)
                    Text("Automate how your files are handled.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                AddRuleMenu().labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.bordered).buttonBorderShape(.circle).fixedSize()
            }
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 8)

            List(selection: Binding(get: { model.selectedRuleID }, set: { if let id = $0 { model.select(id: id) } })) {
                ForEach(model.visibleRules) { RuleRow(rule: $0).tag($0.id) }
                    .onMove { model.moveRules(from: $0, to: $1) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if model.visibleRules.isEmpty {
                    ContentUnavailableView {
                        Label("No rules yet", systemImage: "square.3.layers.3d")
                    } description: {
                        Text("Add a rule, or start from an example.")
                    } actions: {
                        Button("Sort Downloads Example") { model.addRule(.sortDownloads) }
                    }
                }
            }
        }
    }

    private var title: String {
        guard case .folder(let id) = model.selection, let folder = model.folders.first(where: { $0.id == id }) else { return "Rules" }
        return folder.name
    }
}

private struct RuleRow: View {
    @Environment(AppModel.self) private var model
    let rule: Rule

    var body: some View {
        HStack(spacing: 12) {
            RuleSymbol(rule: rule, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name).fontWeight(.medium).lineLimit(1)
                Text(rule.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("Enabled", isOn: Binding(get: { rule.isEnabled }, set: { model.setEnabled($0, rule) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .accessibilityLabel("Turn on \(rule.name)")
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Duplicate") { model.duplicate(rule) }
            Button("Delete…", role: .destructive) { model.ruleToDelete = rule }
        }
    }
}

/// A system symbol for what the rule does first.
struct RuleSymbol: View {
    let rule: Rule
    let size: CGFloat

    var body: some View {
        Image(systemName: rule.actions.first?.type.symbol ?? "folder")
            .font(.system(size: size * 0.45))
            .frame(width: size, height: size)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: size * 0.24))
            .accessibilityHidden(true)
    }
}

extension ActionType {
    var symbol: String {
        switch self {
        case .move: "folder"
        case .copy: "doc.on.doc"
        case .rename: "pencil"
        case .addTags: "tag"
        case .removeTags: "tag.slash"
        case .compress: "archivebox"
        case .trash: "trash"
        }
    }
}
