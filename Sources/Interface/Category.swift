import Core
import SwiftUI

extension AgentCategory {
    static let none = "No Category"
    var title: String { name ?? Self.none }
}

/// The items of a menu that moves a reusable agent to another category.
struct CategoryChoices: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let agent: Agent

    var body: some View {
        Picker("Category", selection: Binding(get: { agent.category }, set: { category in ui.attempt { try store.setCategory(category, of: [agent.id]) } })) {
            ForEach(store.agentCategoryNames, id: \.self) { Text($0.bidi).tag(String?.some($0)) }
            Text(AgentCategory.none).tag(String?.none)
        }
        .pickerStyle(.inline).labelsHidden()
        Divider()
        Button("New Category…") { ui.sheet = .category(.new(for: agent)) }
    }
}

/// Asks for a category by name, with the existing ones to choose from.
struct CategoryField: View {
    @EnvironmentObject private var store: Store
    @Binding var name: String
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            BidiField(prompt: "For example: Development", text: $name, onSubmit: onSubmit)
            let names = store.agentCategoryNames
            if !names.isEmpty {
                Menu { ForEach(names, id: \.self) { choice in Button(choice.bidi) { name = choice } } } label: { Image(systemName: "chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Existing categories")
            }
        }
        .boxed()
    }
}

/// Asks for the name of a new category, or a new name for an existing one.
struct CategoryForm: View {
    enum Purpose {
        /// A category exists while an agent is in it, so a new one starts with an agent.
        case new(for: Agent), rename(AgentCategory)

        var id: String {
            switch self {
            case .new: "new-category"
            case .rename: "rename-category"
            }
        }
    }

    @EnvironmentObject private var store: Store
    let purpose: Purpose

    var body: some View {
        switch purpose {
        case .new(let agent):
            NameForm(title: "New Category", explanation: "\(agent.name.isolated) will move to it.", prompt: "For example: Development", action: "Create") {
                try store.setCategory($0, of: [agent.id])
            }
        case .rename(let category):
            NameForm(title: "Rename Category", explanation: "If another category has the new name, the two become one.", prompt: "For example: Development", action: "Save", currentName: category.title) { name in
                // Read again, for agents that joined or left while the form was open.
                try store.setCategory(name, of: store.reusableAgents.filter { $0.category == category.name }.map(\.id))
            }
        }
    }
}
