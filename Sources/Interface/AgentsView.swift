import Core
import SwiftUI

struct AgentsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var deleting: Agent?
    let project: Project

    var body: some View {
        content.confirmDeletion(of: $deleting)
    }

    @ViewBuilder private var content: some View {
        let agents = store.agents(in: project.id)
        if !agents.isEmpty {
            RecordBrowser(all: agents, matching: store.agents(in: project.id, matching: ui.search), chosenID: $ui.agentID, prompt: "Choose an agent from the list") { agent in
                row(agent).contextMenu { AgentActions(agent: agent, deleting: $deleting) }
            } editor: { AgentEditor(agent: $0) }
        } else {
            ContentUnavailableView {
                Label("No agents yet", systemImage: "person.2")
            } description: {
                Text("An agent is an AI worker with a name and Markdown instructions. A project agent works only here. A reusable agent can work in several projects.")
            } actions: {
                Button("New Agent") { ui.sheet = .agent(.new(in: project)) }.buttonFont().buttonStyle(.borderedProminent).tint(Theme.action)
                AssignAgentMenu(project: project).fixedSize()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ agent: Agent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            BidiText(agent.name).lineLimit(2)
            BidiText(agent.summary).calloutFont().foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 6) {
                Pill(text: agent.scope.label, color: agent.scope.color)
                if let category = agent.category { Text(category.bidi).calloutFont().foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

/// Lets a reusable agent that isn't in the project yet work in it.
struct AssignAgentMenu: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let project: Project

    var body: some View {
        let available = store.reusableAgents.filter { !$0.scope.projectIDs.contains(project.id) }
        Menu("Add Reusable Agent") {
            ForEach(available.byCategory) { category in
                Section(category.title.bidi) {
                    ForEach(category.agents) { agent in
                        Button(agent.name.bidi) {
                            if ui.attempt({ try store.assignAgent(agent.id, to: project.id) }) != nil { ui.agentID = agent.id }
                        }
                    }
                }
            }
            if available.isEmpty { Text(store.reusableAgents.isEmpty ? "There are no reusable agents yet" : "All reusable agents are already here") }
        }
        .redrawnWithAppearance()
    }
}
