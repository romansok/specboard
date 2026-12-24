import Core
import SwiftUI

struct AgentsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let project: Project

    private var agents: [Agent] { store.agents(in: project.id, matching: ui.search) }

    /// The chosen agent, or the first one, so the editor is never empty while agents exist.
    private var selected: Agent? {
        store.agents.first { $0.id == ui.agentID && $0.projectID == project.id } ?? agents.first
    }

    var body: some View {
        let selected = selected
        if store.agents.contains(where: { $0.projectID == project.id }) {
            HStack(spacing: 0) {
                List(agents, selection: Binding(get: { selected?.id }, set: { if let id = $0 { ui.agentID = id } })) { agent in
                    VStack(alignment: .leading, spacing: 3) {
                        BidiText(agent.name).lineLimit(2)
                        BidiText(agent.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(.vertical, 4)
                }
                .scrollContentBackground(.hidden)
                .frame(width: 210)
                .overlay { if agents.isEmpty { Text("No results").foregroundStyle(.secondary) } }
                Divider()
                if let agent = selected {
                    AgentEditor(agent: agent).id(agent.id)
                } else {
                    Text("Choose an agent from the list").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView {
                Label("No agents yet", systemImage: "person.2")
            } description: {
                Text("An agent is an AI worker with a name and Markdown instructions: its role, when to use it and how it works.")
            } actions: {
                Button("New Agent") { ui.sheet = .newAgent }.buttonStyle(.borderedProminent).tint(Theme.action)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AgentEditor: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var confirming = false
    let agent: Agent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // Not edited in place: agents work under this name, so half-typed names must not be saved.
                BidiText(agent.name).font(.system(size: 17, weight: .bold)).lineLimit(1).textSelection(.enabled)
                MarkdownModePicker()
                Menu {
                    Button("Rename…") { ui.sheet = .renameAgent(agent) }
                    Divider()
                    MarkdownExportButtons(document: agent, logName: "Agent \"\(agent.name)\"")
                    Divider()
                    Button("Delete…", role: .destructive) { confirming = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
            }
            .padding(12)
            Divider()
            MarkdownPane(text: ui.field(\.body, of: agent, current: { store.agent(agent.id) }, save: store.update), label: "Agent instructions")
        }
        .confirmationDialog("Delete the agent \"\(agent.name.isolated)\"?", isPresented: $confirming) {
            Button("Delete Agent", role: .destructive) { ui.attempt { try store.deleteAgent(agent.id) } }
        } message: { Text("You can't undo this. The agent will also be removed from the owners of its tasks.") }
    }
}

/// Creates an agent, or renames one.
struct AgentForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let existing: Agent?
    @ViewState private var name = ""
    @ViewState private var problem: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "New Agent" : "Rename Agent").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                BidiField(prompt: "For example: backend-developer", text: $name, autofocus: true, onSubmit: submit).boxed()
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            FormButtons(action: existing == nil ? "Create" : "Save", disabled: trimmed.isEmpty, submit: submit)
        }
        .padding(20).frame(width: 400)
        .onAppear { name = existing?.name ?? "" }
        .onChange(of: name) { problem = nil }
    }

    /// A name that can't be used is explained here, and the form stays open.
    private func submit() {
        guard !trimmed.isEmpty else { return }
        do {
            if let existing {
                guard var agent = store.agent(existing.id) else { return dismiss() }
                agent.name = trimmed
                try store.update(agent)
            } else if let projectID = ui.projectID {
                ui.show(try store.addAgent(projectID: projectID, name: trimmed))
            }
            dismiss()
        } catch let error as StoreError {
            problem = error.localizedDescription
        } catch {
            ui.attempt { throw error }
            dismiss()
        }
    }
}
