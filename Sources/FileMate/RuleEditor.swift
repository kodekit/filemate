import FileMateCore
import SwiftUI

private enum EditorTab: String, CaseIterable {
    case general, conditions, actions
    var title: String { rawValue.capitalized }
}

struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @AppStorage("editorTab") private var tab = EditorTab.general

    var body: some View {
        if let draft = model.draft {
            // Every edit goes through the draft in the model. It is only stored by Save.
            let rule = Binding(get: { model.draft ?? draft }, set: { model.draft = $0 })
            VStack(alignment: .leading, spacing: 0) {
                header(rule).padding(.bottom, 14)
                TabBar(selection: $tab).padding(.bottom, 14)
                switch tab {
                case .general: GeneralTab(rule: rule)
                case .conditions: ConditionsTab(rule: rule)
                case .actions: ActionsTab(rule: rule)
                }
                Spacer(minLength: 12)
                issues
                footer(draft)
            }
            .padding(20)
        } else {
            ContentUnavailableView("No rule selected", systemImage: "slider.horizontal.3", description: Text("Select a rule to edit it."))
        }
    }

    private func header(_ rule: Binding<Rule>) -> some View {
        HStack(spacing: 14) {
            RuleSymbol(rule: rule.wrappedValue, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.wrappedValue.name.isEmpty ? "Untitled" : rule.wrappedValue.name).font(.title2.bold()).lineLimit(1)
                Text(rule.wrappedValue.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Toggle("Enabled", isOn: Binding(get: { rule.wrappedValue.isEnabled }, set: { model.setDraftEnabled($0) })).toggleStyle(.switch).labelsHidden().accessibilityLabel("Rule enabled")
            Menu("More", systemImage: "ellipsis") {
                Button("Dry Run…") { model.preview(isRun: false) }
                Button("Run Now…") { model.preview(isRun: true) }
            }
            .labelStyle(.iconOnly).menuStyle(.button).buttonStyle(.bordered).buttonBorderShape(.circle).menuIndicator(.hidden).fixedSize()
        }
    }

    @ViewBuilder private var issues: some View {
        let found = model.draftIssues
        let isReadyButOff = model.draft?.isEnabled == false && !found.contains { $0.severity == .error }
        if !found.isEmpty || isReadyButOff {
            VStack(alignment: .leading, spacing: 4) {
                if isReadyButOff {
                    Label("This rule is off. Try it with Dry Run, then turn it on with the switch at the top.", systemImage: "power")
                        .foregroundStyle(.secondary).font(.callout).lineLimit(3)
                }
                ForEach(found, id: \.self) { issue in
                    Label(issue.message, systemImage: issue.severity == .error ? "exclamationmark.circle" : "info.circle")
                        .foregroundStyle(issue.severity == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .font(.callout)
                        .lineLimit(3)
                }
            }
            .padding(.bottom, 12)
            // The list above gives way, so the messages are never cut off.
            .layoutPriority(1)
        }
    }

    private func footer(_ draft: Rule) -> some View {
        let isSaved = model.rules.contains { $0.id == draft.id }
        return HStack {
            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(draft) }.disabled(!isSaved)
            Button("Delete", systemImage: "trash", role: .destructive) { model.ruleToDelete = draft }.tint(.red).disabled(!isSaved)
            Spacer()
            if model.isDirty { Button(isSaved ? "Revert" : "Cancel") { model.revert() } }
            Button("Save") { model.requestSave() }.buttonStyle(.borderedProminent).disabled(!model.isDirty)
        }
        .controlSize(.large)
    }
}

/// Rectangular tabs that match the other controls. The system's segmented control is a capsule.
private struct TabBar: View {
    @Binding var selection: EditorTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(EditorTab.allCases, id: \.self) { tab in
                let isSelected = tab == selection
                Button { selection = tab } label: {
                    Text(tab.title).fontWeight(isSelected ? .semibold : .regular)
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7))
    }
}

/// A bold caption above a control, as used throughout the editor.
private struct Field<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content
        }
    }
}

// MARK: General

private struct GeneralTab: View {
    @Environment(AppModel.self) private var model
    @Binding var rule: Rule

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Field(title: "Name") {
                    TextField("Name", text: $rule.name).textFieldStyle(.roundedBorder).controlSize(.large).labelsHidden()
                }
                Field(title: "Watch Folder") {
                    HStack {
                        Picker("Watch Folder", selection: $rule.folderID) {
                            Text("Choose…").tag(UUID?.none)
                            ForEach(model.folders) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .labelsHidden()
                        Button("Add Folder…") { model.chooseFolder() }
                    }
                }
                Field(title: "Run") {
                    Toggle("When files are added", isOn: $rule.runsOnAdded)
                    Toggle("When files are modified", isOn: $rule.runsOnModified)
                    HStack {
                        Toggle("On a schedule", isOn: Binding(get: { rule.schedule != nil }, set: { rule.schedule = $0 ? .hour : nil }))
                        Picker("Interval", selection: Binding(get: { rule.schedule ?? .hour }, set: { rule.schedule = $0 })) {
                            ForEach(ScheduleInterval.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize().disabled(rule.schedule == nil)
                    }
                    Text("Files that are already in the folder are only touched by a schedule or by Run Now.")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("Include subfolders", isOn: $rule.includesSubfolders)
                }
                Divider()
                Field(title: "Description") {
                    TextField("Optional", text: $rule.details, axis: .vertical).lineLimit(3...5)
                        .textFieldStyle(.roundedBorder).labelsHidden()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(2)
        }
    }
}

// MARK: Conditions

private struct ConditionsTab: View {
    @Binding var rule: Rule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Match")
                Picker("Match", selection: $rule.matchMode) {
                    Text("all conditions").tag(MatchMode.all)
                    Text("any condition").tag(MatchMode.any)
                }
                .labelsHidden().fixedSize()
                Spacer()
                Button("Add Condition", systemImage: "plus") { rule.conditions.append(Condition()) }
            }
            List {
                ForEach($rule.conditions) { $condition in
                    ConditionRow(condition: $condition) { rule.conditions.removeAll { $0.id == condition.id } }
                }
                .onMove { rule.conditions.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .textFieldStyle(.roundedBorder)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct ConditionRow: View {
    @Binding var condition: Condition
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("Attribute", selection: Binding(get: { condition.attribute }, set: { condition.setAttribute($0) })) {
                ForEach(ConditionAttribute.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 130)
            if condition.attribute.operators.count > 1 {
                Picker("Test", selection: $condition.op) {
                    ForEach(condition.attribute.operators, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 130)
            }
            value.frame(maxWidth: .infinity, alignment: .leading)
            Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var value: some View {
        switch condition.attribute {
        case .name:
            TextField("Value", text: $condition.text, prompt: Text(condition.op == .matches ? "*.tmp, *.log" : "Text"))
        case .fileExtension: TextField("Value", text: $condition.text, prompt: Text("pdf, docx"))
        case .tag: TextField("Value", text: $condition.text, prompt: Text("Tag"))
        case .source: TextField("Value", text: $condition.text, prompt: Text("example.com"))
        case .kind:
            Picker("Kind", selection: $condition.kind) {
                ForEach(FileKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
        case .itemType:
            Picker("Type", selection: $condition.isFolder) {
                Text("is a file").tag(false)
                Text("is a folder").tag(true)
            }
            .labelsHidden()
        case .size:
            HStack(spacing: 6) {
                TextField("Size", value: $condition.number, format: .number).frame(maxWidth: 70)
                if condition.op == .between {
                    Text("and")
                    TextField("Upper size", value: $condition.upperNumber, format: .number).frame(maxWidth: 70)
                }
                Picker("Unit", selection: $condition.sizeUnit) {
                    ForEach(SizeUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        case .dateAdded, .dateCreated, .dateModified:
            if condition.op == .before || condition.op == .after {
                DatePicker("Date", selection: $condition.date, displayedComponents: .date).labelsHidden()
            } else {
                HStack(spacing: 6) {
                    TextField("Amount", value: $condition.amount, format: .number).frame(maxWidth: 60)
                    Picker("Unit", selection: $condition.timeUnit) {
                        ForEach(TimeUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}

// MARK: Actions

private struct ActionsTab: View {
    @Binding var rule: Rule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Steps run from top to bottom. Drag to reorder.").foregroundStyle(.secondary)
                Spacer()
                Menu("Add Action", systemImage: "plus") {
                    ForEach(ActionType.allCases, id: \.self) { type in
                        Button(type.title, systemImage: type.symbol) { rule.actions.append(RuleAction(type)) }
                    }
                }
                .fixedSize()
            }
            List {
                ForEach($rule.actions) { $action in
                    ActionRow(action: $action) { rule.actions.removeAll { $0.id == action.id } }
                }
                .onMove { rule.actions.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .textFieldStyle(.roundedBorder)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct ActionRow: View {
    @Binding var action: RuleAction
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: action.type.symbol).frame(width: 20).foregroundStyle(.tint)
                Picker("Action", selection: $action.type) {
                    ForEach(ActionType.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
                Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) { settings }
                .padding(.leading, 28)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var settings: some View {
        switch action.type {
        case .move, .copy:
            row("Folder") {
                HStack {
                    Text(action.destination.isEmpty ? "None" : PathTools.abbreviated(action.destination))
                        .foregroundStyle(action.destination.isEmpty ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle).help(action.destination)
                    Button("Choose…") {
                        if let path = FolderPanel.choose(prompt: "Choose", message: "Choose the destination folder.", start: action.destination) {
                            action.destination = PathTools.canonical(path)
                        }
                    }
                }
            }
            row("Subfolder") { PatternField(text: $action.subfolder, prompt: "Optional, such as {year}/{month}") }
            if PatternToken.hasDate(in: action.subfolder) { dateRow }
            if !action.subfolder.isEmpty, !action.destination.isEmpty { preview(PatternPreview.folder(for: action)) }
            row("") { Toggle("Create missing folders", isOn: $action.createsMissingFolders) }
            conflictRow
        case .rename:
            row("New name") { PatternField(text: $action.pattern, prompt: "{date} {name}") }
            if PatternToken.hasDate(in: action.pattern) { dateRow }
            preview(PatternPreview.fileName(for: action))
            conflictRow
        case .addTags, .removeTags:
            row("Tags") {
                TextField("Tags", text: Binding(
                    get: { action.tags.joined(separator: ",") },
                    set: { action.tags = $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
                ), prompt: Text("Work, Invoice")).labelsHidden()
            }
        case .compress:
            row("") { Toggle("Keep the original", isOn: $action.keepsOriginal) }
            if !action.keepsOriginal { note("The original goes to the Trash. Later steps act on the ZIP file.") }
            conflictRow
        case .trash: note("Files stay in the Trash until you empty it.")
        }
    }

    private func row(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        row("") { Text(text).font(.callout).foregroundStyle(.secondary) }
    }

    private var dateRow: some View {
        row("Dates from") {
            Picker("Dates from", selection: $action.dateSource) {
                ForEach(DateSource.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private var conflictRow: some View {
        row("If name exists") {
            Picker("If name exists", selection: $action.conflictPolicy) {
                ForEach(ConflictPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize()
        }
    }

    private func preview(_ result: Result<String, FileMateError>) -> some View {
        row("Preview") {
            switch result {
            case .success(let text): Text(text).font(.callout).lineLimit(1).truncationMode(.middle)
            case .failure(let error): Text(error.message).font(.callout).foregroundStyle(.red)
            }
        }
    }
}

/// A text field with a menu that inserts tokens.
private struct PatternField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack {
            TextField("Pattern", text: $text, prompt: Text(prompt)).labelsHidden()
            Menu("Insert", systemImage: "curlybraces") {
                ForEach(PatternToken.allCases, id: \.self) { token in
                    Button("\(token.title)  \(token.placeholder)") { text += token.placeholder }
                }
            }
            .labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help("Insert a token")
        }
    }
}
