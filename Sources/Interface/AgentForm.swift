import Core
import SwiftUI

/// Asks for the name of a new agent, or a new name for an existing one.
struct AgentForm: View {
    enum Purpose {
        case new(in: Project), newReusable(category: String?), rename(Agent)

        var id: String {
            switch self {
            case .new: "new-agent"
            case .newReusable: "new-reusable-agent"
            case .rename(let agent): agent.id
            }
        }
    }

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let purpose: Purpose
    @ViewState private var category: String

    init(purpose: Purpose) {
        self.purpose = purpose
        let category: String? = if case .newReusable(let category) = purpose { category } else { nil }
        _category = ViewState(initialValue: category ?? "")
    }

    private let prompt = "For example: backend-developer"

    var body: some View {
        switch purpose {
        case .new(let project):
            NameForm(title: "New Project Agent", explanation: "Works only in \(project.name.isolated).", prompt: prompt, action: "Create") {
                ui.show(try store.addAgent(projectID: project.id, name: $0))
            }
        case .newReusable:
            NameForm(title: "New Reusable Agent", explanation: "Can work in any project you assign it to.", prompt: prompt, action: "Create") { name in
                let category = category.trimmingCharacters(in: .whitespaces)
                ui.show(try store.addReusableAgent(name: name, category: category.isEmpty ? nil : category))
            } more: { submit in
                VStack(alignment: .leading, spacing: 6) {
                    Text("Category")
                    CategoryField(name: $category, onSubmit: submit)
                }
            }
        case .rename(let agent):
            NameForm(title: "Rename Agent", explanation: agent.scope.projectIDs.count > 1 ? "The name changes in all its projects." : nil,
                     prompt: prompt, action: "Save", currentName: agent.name) { name in
                // Read again, so the new name doesn't bring back older instructions. Nothing to rename if it was deleted meanwhile.
                guard var current = store.agent(agent.id) else { return }
                current.name = name
                try store.update(current)
            }
        }
    }
}
