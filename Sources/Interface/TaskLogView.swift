import Core
import SwiftUI

/// The history of a task, newest first.
struct TaskLogView: View {
    @EnvironmentObject private var store: Store
    let task: BoardTask

    var body: some View {
        // Read again whenever the store publishes a change, which is when the history can have grown.
        switch Result(catching: { try store.changes(of: task.id) }) {
        case .success(let changes) where changes.isEmpty:
            message("No changes yet. Edits to this task and its status will be listed here.")
        case .success(let changes):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) { ForEach(changes.reversed()) { ChangeCard(change: $0) } }
            }
        case .failure(let error):
            message("The log can't be read: \(error.localizedDescription)")
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ChangeCard: View {
    let change: TaskChange
    @ViewState private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Byline(author: change.author, time: change.time)
            switch change.field {
            case .created:
                Text("Created the task")
            case .description:
                // Can be long, so it opens on request.
                DisclosureGroup("Changed the description", isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        text("Before", change.old)
                        text("After", change.new)
                    }
                    .padding(.top, 6)
                }
            case .title, .status, .priority, .type, .labels, .spec:
                Text("Changed the \(change.field.rawValue)")
                BidiText(change.shown(change.old)).strikethrough().foregroundStyle(.secondary)
                BidiText(change.shown(change.new))
            }
        }
        .textSelection(.enabled)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
    }

    private func text(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.bold()).foregroundStyle(.secondary)
            MarkdownBlocks(source: change.shown(value), onToggle: nil)
        }
    }
}

extension TaskChange {
    /// A value the way the rest of the app shows it.
    func shown(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return field == .title || field == .description ? "Empty" : "None" }
        return switch field {
        case .status: Status(rawValue: value)?.label ?? value
        case .priority: Priority.allCases.first { $0.apiName == value }?.label ?? value
        case .type: TaskType(rawValue: value)?.label ?? value
        case .created, .title, .description, .labels, .spec: value
        }
    }
}
