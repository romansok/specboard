import Core
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var deleting: Project?

    var body: some View {
        NavigationSplitView {
            List(selection: $ui.projectID) {
                Section("Projects") {
                    ForEach(store.projects) { project in
                        Label { Text(project.name.bidi).lineLimit(1) } icon: { Image(systemName: "folder.fill").foregroundStyle(Theme.blue) }
                            .badge(store.items.filter { $0.projectID == project.id && $0.status != .done }.count)
                            .tag(project.id)
                            .contextMenu {
                                Button("Import Specs…") { ui.chooseSpecs(for: project.id) }
                                Button("Rename…") { ui.sheet = .renameProject(project) }
                                Button("Delete…", role: .destructive) { deleting = project }
                            }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 320)
            .safeAreaInset(edge: .bottom) {
                Button { ui.sheet = .newProject } label: { Label("New Project", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        } detail: {
            if let project = store.projects.first(where: { $0.id == ui.projectID }) {
                VStack(spacing: 0) {
                    header(project)
                    Divider()
                    switch ui.tab {
                    case .board: BoardView(project: project)
                    case .specs: SpecsView(project: project)
                    }
                }
                .background(Theme.canvas)
                .navigationTitle(project.name.bidi)
            } else {
                ContentUnavailableView {
                    Label("No project open", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Each project has a task board and specs.")
                } actions: {
                    Button("New Project") { ui.sheet = .newProject }.buttonStyle(.borderedProminent).tint(Theme.action)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            }
        }
        .toolbarBackground(Theme.canvas, for: .windowToolbar)
        .onAppear(perform: selectValidProject)
        .onChange(of: store.projects) { selectValidProject() }
        .sheet(item: $ui.sheet) { sheet in
            Group {
                switch sheet {
                case .newProject: ProjectForm(existing: nil)
                case .renameProject(let project): ProjectForm(existing: project)
                case .newItem(let status, let specID): NewItemForm(status: status, specID: specID)
                case .importSpecs(let urls, let projectID): ImportForm(urls: urls, projectID: projectID)
                }
            }
        }
        .confirmationDialog("Delete the project \"\((deleting?.name ?? "").isolated)\"?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete Project", role: .destructive) { store.deleteProject(project.id) }
        } message: { _ in Text("All of its tasks and specs will be permanently deleted.") }
        .alert("Something went wrong", isPresented: .init(
            get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("Close") {}
        } message: { Text(store.errorMessage ?? "") }
    }

    private func header(_ project: Project) -> some View {
        HStack(spacing: 12) {
            Picker("View", selection: $ui.tab) {
                Text("Board").tag(UI.Tab.board)
                Text("Specs").tag(UI.Tab.specs)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                BidiField(prompt: "Search", text: $ui.search)
                if !ui.search.isEmpty {
                    Button { ui.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .boxedEditor()
            .frame(width: 220)
            if ui.tab == .specs {
                Button { ui.chooseSpecs(for: project.id) } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .help("Import Markdown files or a folder")
            }
            Button {
                if ui.tab == .board { ui.sheet = .newItem(.todo, specID: nil) }
                else if let spec = store.addSpec(projectID: project.id) { ui.search = ""; ui.specID = spec.id }
            } label: { Label(ui.tab == .board ? "New Task" : "New Spec", systemImage: "plus") }
                .buttonStyle(.borderedProminent).tint(Theme.action)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func selectValidProject() {
        if !store.projects.contains(where: { $0.id == ui.projectID }) { ui.projectID = store.projects.first?.id }
    }
}

private struct ProjectForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let existing: Project?
    @ViewState private var name = ""
    @ViewState private var key = ""
    @ViewState private var keyEdited = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private var keyProblem: String? {
        if existing != nil || trimmed.isEmpty { return nil }
        if key.isEmpty { return "Enter a short key in English letters, such as WEB." }
        return store.isKeyAvailable(key) ? nil : "The key \(key) is already in use."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "New Project" : "Rename Project").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                BidiField(prompt: "For example: Website redesign", text: $name, autofocus: true, onSubmit: submit).boxed()
            }
            if existing == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Key for task numbers")
                    HStack {
                        TextField("WEB", text: Binding(get: { key }, set: {
                            keyEdited = true
                            key = String($0.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
                        }))
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                        Text("The first task will be \(key.isEmpty ? "WEB" : key)-1").foregroundStyle(.secondary)
                    }
                    if let keyProblem { Text(keyProblem).font(.callout).foregroundStyle(.red) }
                }
            }
            FormButtons(action: existing == nil ? "Create" : "Save", disabled: trimmed.isEmpty || keyProblem != nil, submit: submit)
        }
        .padding(20).frame(width: 400)
        .onAppear { name = existing?.name ?? "" }
        .onChange(of: name) { if !keyEdited { key = freeKey() } }
    }

    private func freeKey() -> String {
        let base = Store.suggestedKey(for: name)
        return store.isKeyAvailable(base) ? base : (2...).lazy.map { "\(base)\($0)" }.first(where: store.isKeyAvailable)!
    }

    private func submit() {
        guard !trimmed.isEmpty, keyProblem == nil else { return }
        if let existing { store.renameProject(existing.id, to: trimmed) }
        else if let project = store.addProject(name: trimmed, key: key) { ui.projectID = project.id }
        dismiss()
    }
}

private struct NewItemForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    @ViewState var status: Status
    let specID: String?
    @ViewState private var title = ""
    @ViewState private var kind = Kind.task
    @ViewState private var priority = Priority.medium

    private var trimmed: String { title.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Task").font(.title2.bold())
            BidiField(prompt: "What needs to be done?", text: $title, font: .systemFont(ofSize: 15), autofocus: true, onSubmit: submit).boxed()
            HStack(spacing: 12) {
                Choice(title: "Type", selection: $kind, options: Kind.allCases, label: \.label)
                Choice(title: "Priority", selection: $priority, options: Priority.allCases, label: \.label)
                Choice(title: "Status", selection: $status, options: Status.allCases, label: \.label)
            }
            if let spec = store.spec(specID) {
                Label("Will be linked to: \(spec.title.isolated)", systemImage: "doc.text").foregroundStyle(.secondary).lineLimit(1)
            }
            FormButtons(action: "Create", disabled: trimmed.isEmpty, submit: submit)
        }
        .padding(20).frame(width: 480)
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        if let id = ui.projectID, let item = store.addItem(projectID: id, title: trimmed, status: status,
                                                          priority: priority, kind: kind, specID: specID),
           ui.tab == .board { ui.search = ""; ui.itemID = item.id }
        dismiss()
    }
}

struct FormButtons: View {
    @Environment(\.dismiss) private var dismiss
    let action: String
    let disabled: Bool
    let submit: () -> Void
    var body: some View {
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(action, action: submit).buttonStyle(.borderedProminent).tint(Theme.action)
                .keyboardShortcut(.defaultAction).disabled(disabled)
        }
    }
}

struct Choice<T: Identifiable & Hashable>: View {
    let title: String
    @Binding var selection: T
    let options: [T]
    let label: (T) -> String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Picker(title, selection: $selection) {
                ForEach(options) { Text(label($0)).tag($0) }
            }
            .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
