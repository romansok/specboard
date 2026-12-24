import Core
import SwiftUI

/// The conversation about a task. Anything written here is the admin's.
struct CommentsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @ViewState private var deleting: Comment?
    let task: BoardTask

    private var draft: Binding<String> { Binding(get: { ui.commentDrafts[task.id] ?? "" }, set: { ui.commentDrafts[task.id] = $0 }) }

    var body: some View {
        let comments = store.comments(on: task.id)
        VStack(alignment: .leading, spacing: 10) {
            if comments.isEmpty {
                Text("No comments yet. Agents can talk to each other and to you here.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) { ForEach(comments, content: card) }
                }
                .defaultScrollAnchor(.bottom)
            }
            BidiEditor(text: draft, label: "New comment").frame(height: 84).boxedEditor()
            HStack {
                Text("As \(Actor.adminName)").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Comment") { ui.addComment(to: task, in: store) }
                    .buttonStyle(.borderedProminent).tint(Theme.action)
                    .keyboardShortcut(.return).help("Command-Return")
                    .disabled(draft.wrappedValue.allSatisfy(\.isWhitespace))
            }
        }
        .confirmationDialog("Delete the comment by \((deleting?.author ?? "").isolated)?", isPresented: .init(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { comment in
            Button("Delete Comment", role: .destructive) { ui.attempt { try store.deleteComment(comment.id) } }
        } message: { _ in Text("You can't undo this.") }
    }

    private func card(_ comment: Comment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Byline(author: comment.author, time: comment.created)
            MarkdownBlocks(source: comment.body, onToggle: nil)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
        .contextMenu {
            Button("Copy") { NSPasteboard.general.copy(comment.body) }
            Button("Delete…", role: .destructive) { deleting = comment }
        }
    }
}

/// Who did something on a task, and when.
struct Byline: View {
    let author: String
    let time: Date

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "person").foregroundStyle(.secondary)
            Text(author.bidi).fontWeight(.semibold).lineLimit(1)
                .foregroundStyle(author == Actor.adminName ? Theme.orange : Theme.blue)
            Spacer(minLength: 4)
            Text(time.formatted(.dateTime.day().month().hour().minute())).foregroundStyle(.secondary).fixedSize()
        }
        .font(.callout)
    }
}
