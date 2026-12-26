import Core
import SwiftUI

/// Asks for the name of a new agent, or a new name for an existing one.
struct AgentForm: View {
    enum Purpose {
        case new(in: Project), newReusable, rename(Agent)

        var id: String {
            switch self {
            case .new: "new-agent"
            case .newReusable: "new-reusable-agent"
            case .rename(let agent): agent.id
            }
        }

        fileprivate var title: String {
            switch self {
            case .new: "New Project Agent"
            case .newReusable: "New Reusable Agent"
            case .rename: "Rename Agent"
            }
        }

        fileprivate var explanation: String? {
            switch self {
            case .new(let project): "Works only in \(project.name.isolated)."
            case .newReusable: "Can work in any project you assign it to."
            case .rename(let agent): agent.scope.projectIDs.count > 1 ? "The name changes in all its projects." : nil
            }
        }

        fileprivate var action: String { if case .rename = self { "Save" } else { "Create" } }
        fileprivate var currentName: String { if case .rename(let agent) = self { agent.name } else { "" } }
    }

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let purpose: Purpose
    @ViewState private var name = ""
    @ViewState private var problem: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(purpose.title).font(.title2.bold())
            if let explanation = purpose.explanation { Text(explanation).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                BidiField(prompt: "For example: backend-developer", text: $name, autofocus: true, onSubmit: submit).boxed()
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            FormButtons(action: purpose.action, disabled: trimmed.isEmpty, submit: submit)
        }
        .padding(20).frame(width: 400)
        .onAppear { name = purpose.currentName }
        .onChange(of: name) { problem = nil }
    }

    /// A name that can't be used is explained here, and the form stays open.
    private func submit() {
        guard !trimmed.isEmpty else { return }
        do {
            try save()
            dismiss()
        } catch let error as StoreError {
            problem = error.localizedDescription
        } catch {
            ui.attempt { throw error }
            dismiss()
        }
    }

    private func save() throws {
        switch purpose {
        case .new(let project): ui.show(try store.addAgent(projectID: project.id, name: trimmed))
        case .newReusable: ui.show(try store.addReusableAgent(name: trimmed))
        case .rename(let agent):
            // Read again, so the new name doesn't bring back older instructions. Nothing to rename if it was deleted meanwhile.
            guard var current = store.agent(agent.id) else { return }
            current.name = trimmed
            try store.update(current)
        }
    }
}
