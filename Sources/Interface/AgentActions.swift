import Core
import SwiftUI

/// What can be done with an agent of either type, wherever it is shown.
struct AgentActions: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let agent: Agent
    /// The agent to delete once the user confirms it.
    @Binding var deleting: Agent?

    var body: some View {
        Button("Rename…") { ui.sheet = .agent(.rename(agent)) }
        if agent.scope.isReusable {
            Menu("Category") { CategoryChoices(agent: agent) }
        } else {
            Button("Make Reusable") { ui.attempt { try store.makeAgentReusable(agent.id) } }
        }
        Divider()
        MarkdownExportButtons(document: agent, logName: "Agent \"\(agent.name)\"")
        Divider()
        Button("Delete…", role: .destructive) { deleting = agent }
    }
}

extension View {
    func confirmDeletion(of agent: Binding<Agent?>) -> some View { modifier(ConfirmAgentDeletion(agent: agent)) }
}

private struct ConfirmAgentDeletion: ViewModifier {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Binding var agent: Agent?

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete the agent \"\((agent?.name ?? "").isolated)\"?", isPresented: .init(
            get: { agent != nil }, set: { if !$0 { agent = nil } }), presenting: agent) { agent in
            Button("Delete Agent", role: .destructive) { ui.attempt { try store.deleteAgent(agent.id) } }
        } message: { agent in
            Text("You can't undo this. The agent will also be removed from \(agent.scope.isReusable ? "all its projects and " : "")the owners of its tasks.")
        }
    }
}
