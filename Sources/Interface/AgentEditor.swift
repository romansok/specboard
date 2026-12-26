import Core
import SwiftUI

/// Shows one agent of either type, in its project or on its own.
struct AgentEditor: View {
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
                    Button("Rename…") { ui.sheet = .agent(.rename(agent)) }
                    if !agent.scope.isReusable { Button("Make Reusable") { ui.attempt { try store.makeAgentReusable(agent.id) } } }
                    Divider()
                    MarkdownExportButtons(document: agent, logName: "Agent \"\(agent.name)\"")
                    Divider()
                    Button("Delete…", role: .destructive) { confirming = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
            }
            .padding(12)
            Divider()
            if agent.scope.isReusable {
                AssignmentBar(agent: agent)
                Divider()
            }
            MarkdownPane(text: ui.field(\.body, of: agent, current: { store.agent(agent.id) }, save: store.update), label: "Agent instructions")
        }
        .confirmationDialog("Delete the agent \"\(agent.name.isolated)\"?", isPresented: $confirming) {
            Button("Delete Agent", role: .destructive) { ui.attempt { try store.deleteAgent(agent.id) } }
        } message: { Text("You can't undo this. The agent will also be removed from \(agent.scope.isReusable ? "all its projects and " : "")the owners of its tasks.") }
    }
}

/// Says where a reusable agent works and its category, and changes them.
private struct AssignmentBar: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let agent: Agent

    private var summary: String {
        let names = agent.scope.projectIDs.compactMap { store.project($0)?.name.isolated }
        return names.isEmpty ? "Reusable agent. Not assigned to any project yet." : "Reusable agent. Changes apply in: \(names.joined(separator: ", "))"
    }

    private func isAssigned(to project: Project) -> Binding<Bool> {
        Binding(get: { agent.scope.projectIDs.contains(project.id) }, set: { assigned in
            ui.attempt {
                if assigned { try store.assignAgent(agent.id, to: project.id) } else { try store.unassignAgent(agent.id, from: project.id) }
            }
        })
    }

    var body: some View {
        HStack {
            Text(summary).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Menu("Category: \((agent.category ?? "None").isolated)") { CategoryChoices(agent: agent) }
                .redrawnWithAppearance()
                .fixedSize()
            Menu("Projects") {
                ForEach(store.projects) { Toggle($0.name.bidi, isOn: isAssigned(to: $0)) }
                if store.projects.isEmpty { Text("There are no projects yet") }
            }
            .redrawnWithAppearance()
            .fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
