import Core
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var deleting: Project?

    var body: some View {
        NavigationSplitView {
            List(selection: $ui.place) {
                Section("Projects") {
                    ForEach(store.projects) { project in
                        Label { Text(project.name.bidi).lineLimit(1) } icon: { Image(systemName: "folder.fill").foregroundStyle(Theme.blue) }
                            .badge(store.openTaskCount(in: project.id))
                            .tag(UI.Place.project(project.id))
                            .contextMenu {
                                Button("Import Specs…") { ui.chooseSpecs(for: project.id) }
                                Button("Rename…") { ui.sheet = .renameProject(project) }
                                Button("Delete…", role: .destructive) { deleting = project }
                            }
                    }
                }
                Section("Reusable Agents") {
                    ForEach(store.reusableAgents) { agent in
                        Label { Text(agent.name.bidi).lineLimit(1) } icon: { Image(systemName: "person.fill").foregroundStyle(Theme.orange) }
                            .tag(UI.Place.reusableAgent(agent.id))
                    }
                    if store.reusableAgents.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 320)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Button { ui.sheet = .newProject } label: { Label("New Project", systemImage: "plus") }
                    Button { ui.sheet = .agent(.newReusable) } label: { Label("New Reusable Agent", systemImage: "plus") }
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        } detail: {
            if let project = store.project(ui.projectID) {
                VStack(spacing: 0) {
                    header(project)
                    Divider()
                    switch ui.tab {
                    case .board: BoardView(project: project)
                    case .specs: SpecsView(project: project)
                    case .agents: AgentsView(project: project)
                    }
                }
                .background(Theme.canvas)
                .navigationTitle(project.name.bidi)
            } else if case .reusableAgent(let id) = ui.place, let agent = store.agent(id) {
                AgentEditor(agent: agent).id(agent.id)
                    .background(Theme.canvas)
                    .navigationTitle("Reusable Agent")
            } else {
                ContentUnavailableView {
                    Label("No project open", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Each project has a task board, specs and agents.")
                } actions: {
                    Button("New Project") { ui.sheet = .newProject }.buttonStyle(.borderedProminent).tint(Theme.action)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            }
        }
        .toolbarBackground(Theme.canvas, for: .windowToolbar)
        .onAppear { ui.keepValidPlace(in: store) }
        .onChange(of: store.projects) { ui.keepValidPlace(in: store) }
        .onChange(of: store.agents) { ui.keepValidPlace(in: store) }
        .sheet(item: $ui.sheet) { sheet in
            Group {
                switch sheet {
                case .newProject: ProjectForm(existing: nil)
                case .renameProject(let project): ProjectForm(existing: project)
                case .newTask(let status, let specID): NewTaskForm(status: status, specID: specID)
                case .importSpecs(let urls, let projectID): ImportForm(urls: urls, projectID: projectID)
                case .agent(let purpose): AgentForm(purpose: purpose)
                case .projectInstructions: ProjectInstructionsView(projectKey: store.project(ui.projectID)?.key)
                }
            }
        }
        .confirmationDialog("Delete the project \"\((deleting?.name ?? "").isolated)\"?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete Project", role: .destructive) { ui.attempt { try store.deleteProject(project.id) } }
        } message: { _ in Text("All of its tasks, specs and project agents will be permanently deleted. Reusable agents are kept.") }
        .alert("Something went wrong", isPresented: .init(
            get: { ui.errorMessage != nil }, set: { if !$0 { ui.errorMessage = nil } })) {
            Button("Close") {}
        } message: { Text(ui.errorMessage ?? "") }
    }

    private func header(_ project: Project) -> some View {
        HStack(spacing: 12) {
            Picker("View", selection: $ui.tab) {
                Text("Board").tag(UI.Tab.board)
                Text("Specs").tag(UI.Tab.specs)
                Text("Agents").tag(UI.Tab.agents)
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
            if ui.tab == .agents { AssignAgentMenu(project: project).fixedSize() }
            newButton(project)
                .buttonStyle(.borderedProminent).tint(Theme.action)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private func newButton(_ project: Project) -> some View {
        switch ui.tab {
        case .board: Button { ui.sheet = .newTask(.todo, specID: nil) } label: { Label("New Task", systemImage: "plus") }
        case .specs: Button { ui.addSpec(to: project.id, in: store) } label: { Label("New Spec", systemImage: "plus") }
        case .agents: Button { ui.sheet = .agent(.new(in: project)) } label: { Label("New Agent", systemImage: "plus") }
        }
    }
}

struct ProjectForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let existing: Project?
    @ViewState private var draft = ProjectDraft()

    private var keyProblem: String? { existing == nil ? draft.keyProblem(in: store) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "New Project" : "Rename Project").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                BidiField(prompt: "For example: Website redesign", text: $draft.name, autofocus: true, onSubmit: submit).boxed()
            }
            if existing == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Key for task numbers")
                    HStack {
                        TextField("WEB", text: Binding(get: { draft.key }, set: { draft.write(key: $0) }))
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                        Text("The first task will be \(draft.key.isEmpty ? "WEB" : draft.key)-1").foregroundStyle(.secondary)
                    }
                    if let keyProblem { Text(keyProblem).font(.callout).foregroundStyle(.red) }
                }
            }
            FormButtons(action: existing == nil ? "Create" : "Save", disabled: draft.trimmedName.isEmpty || keyProblem != nil, submit: submit)
        }
        .padding(20).frame(width: 400)
        .onAppear { draft.name = existing?.name ?? "" }
        .onChange(of: draft.name) { draft.suggestKey(from: store) }
    }

    private func submit() {
        guard !draft.trimmedName.isEmpty, keyProblem == nil else { return }
        if let existing { ui.attempt { try store.renameProject(existing.id, to: draft.trimmedName) } }
        else if let project = ui.attempt({ try store.addProject(name: draft.trimmedName, key: draft.key) }) { ui.projectID = project.id }
        dismiss()
    }
}

struct NewTaskForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    @ViewState var status: Status
    let specID: String?
    @ViewState private var title = ""
    @ViewState private var type = TaskType.task
    @ViewState private var priority = Priority.medium

    private var trimmed: String { title.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Task").font(.title2.bold())
            BidiField(prompt: "What needs to be done?", text: $title, font: .systemFont(ofSize: 15), autofocus: true, onSubmit: submit).boxed()
            HStack(spacing: 12) {
                Choice(title: "Type", selection: $type, options: TaskType.allCases, label: \.label)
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
        if let id = ui.projectID, let task = ui.attempt({
            try store.addTask(projectID: id, title: trimmed, status: status, priority: priority, type: type, specID: specID)
        }), ui.tab == .board { ui.show(task) }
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
