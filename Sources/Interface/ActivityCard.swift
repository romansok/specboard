import Core
import SwiftUI

/// Something that happened on a task, such as a comment or an edit: who did it, when, and what it was.
struct ActivityCard<Content: View>: View {
    let author: String
    let time: Date
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            byline
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9))
    }

    private var byline: some View {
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
