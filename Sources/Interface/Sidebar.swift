import Core
import SwiftUI

/// The projects, and the reusable agents by category.
struct Sidebar: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var deleting: Project?
    @ViewState private var deletingAgent: Agent?
    @ViewState private var removing: AgentCategory?

    var body: some View {
        List(selection: $ui.place) {
            Section {
                ForEach(store.projects, content: row)
            } header: { title("Projects") }
            Section {
                let categories = store.reusableAgents.byCategory
                if categories.isEmpty { Text("None yet").listFont().foregroundStyle(.secondary) }
                // Until there is a category, a single "No Category" group would only add a level.
                else if categories.map(\.name) == [nil] { ForEach(store.reusableAgents, content: row) }
                else { ForEach(categories, content: group) }
            } header: { title("Reusable Agents") }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 320)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Button { ui.sheet = .newProject } label: { Label("New Project", systemImage: "plus") }
                Button { ui.sheet = .agent(.newReusable(category: nil)) } label: { Label("New Reusable Agent", systemImage: "plus") }
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .confirmationDialog("Delete the project \"\((deleting?.name ?? "").isolated)\"?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete Project", role: .destructive) { ui.attempt { try store.deleteProject(project.id) } }
        } message: { _ in Text("All of its tasks, specs and project agents will be permanently deleted. Reusable agents are kept.") }
        .confirmationDialog("Remove the category \"\((removing?.name ?? "").isolated)\"?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { category in
            Button("Remove Category") { ui.attempt { try store.setCategory(nil, of: category.agents.map(\.id)) } }
        } message: { _ in Text("Its agents are kept, without a category.") }
        .confirmDeletion(of: $deletingAgent)
    }

    private func title(_ text: String) -> some View { Text(text).listFont(11, weight: .semibold) }

    private func row(_ project: Project) -> some View {
        Label { Text(project.name.bidi).listFont().lineLimit(1) } icon: { Image(systemName: "folder.fill").foregroundStyle(Theme.blue) }
            .badge(store.openTaskCount(in: project.id))
            .tag(UI.Place.project(project.id))
            .contextMenu {
                Button("Import Specs…") { ui.chooseSpecs(for: project.id) }
                Button("Rename…") { ui.sheet = .renameProject(project) }
                Button("Delete…", role: .destructive) { deleting = project }
            }
    }

    private func row(_ agent: Agent) -> some View {
        Label { Text(agent.name.bidi).listFont().lineLimit(1) } icon: { Image(systemName: "person.fill").foregroundStyle(Theme.orange) }
            .tag(UI.Place.reusableAgent(agent.id))
            .contextMenu { AgentActions(agent: agent, deleting: $deletingAgent) }
    }

    /// Not a `DisclosureGroup`: in a sidebar those leave old rows on screen when agents move, and push the projects aside.
    @ViewBuilder private func group(_ category: AgentCategory) -> some View {
        let isExpanded = ui.isExpanded(category.name)
        Button { isExpanded.wrappedValue.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right").textFont(10, weight: .semibold).frame(width: 12)
                Text(category.title.bidi).listFont().lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded.wrappedValue ? "Open" : "Closed")
        .contextMenu {
            Button("New Agent Here…") { ui.sheet = .agent(.newReusable(category: category.name)) }
            if category.name != nil {
                Button("Rename Category…") { ui.sheet = .category(.rename(category)) }
                Button("Remove Category…") { removing = category }
            }
        }
        if isExpanded.wrappedValue {
            ForEach(category.agents) { row($0).padding(.leading, 14) }
        }
    }
}
