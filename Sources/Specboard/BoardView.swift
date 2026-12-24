import Core
import SwiftUI

struct BoardView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let project: Project

    var body: some View {
        HStack(spacing: 0) {
            GeometryReader { area in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Status.allCases) { ColumnView(status: $0, items: visible($0)) }
                    }
                    .padding(12)
                    .frame(width: max(area.size.width, 700), height: area.size.height)
                }
            }
            if let item = store.item(ui.itemID) {
                Divider()
                ItemDetail(item: item).id(item.id).frame(width: 330)
            }
        }
    }

    private func visible(_ status: Status) -> [Item] {
        let query = ui.search.trimmingCharacters(in: .whitespaces)
        return store.column(status, in: project.id).filter {
            query.isEmpty || "\(store.key(for: $0)) \($0.title) \($0.body) \($0.labels)".localizedCaseInsensitiveContains(query)
        }
    }
}

private struct ColumnView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let status: Status
    let items: [Item]
    @ViewState private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(status == .inProgress ? Theme.brightOrange : status.color).frame(width: 9, height: 9)
                Text(status.label).font(.headline).lineLimit(1).fixedSize()
                Pill(text: "\(items.count)", color: status.color).monospacedDigit()
                Spacer()
                Button { ui.sheet = .newItem(status, specID: nil) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("New task in \(status.label)")
                    .accessibilityLabel("New task in \(status.label)")
            }
            .padding(.horizontal, 4)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { CardView(item: $0) }
                }
                .padding(2)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.column, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.brightOrange, lineWidth: targeted ? 2 : 0))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, store.item(id) != nil else { return false }
            store.move(id, to: status)
            return true
        } isTargeted: { targeted = $0 }
    }
}

private struct CardView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let item: Item
    @ViewState private var targeted = false
    @ViewState private var confirming = false
    @ViewState private var hovering = false
    private var selected: Bool { ui.itemID == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BidiText(item.title).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .strikethrough(item.status == .done).foregroundStyle(item.status == .done ? .secondary : .primary)
            if !item.labelList.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(item.labelList.prefix(3).enumerated()), id: \.offset) { Pill(text: $1, color: Theme.blue) }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: item.kind.icon).foregroundStyle(item.kind.color).help(item.kind.label)
                    .accessibilityLabel(item.kind.label)
                Text(store.key(for: item)).foregroundStyle(.secondary)
                if item.specID != nil { Image(systemName: "doc.text").foregroundStyle(.secondary).help("Linked to a spec") }
                Spacer()
                if item.priority != .medium {
                    Text(item.priority.label).foregroundStyle(item.priority.color)
                        .fontWeight(item.priority == .urgent ? .semibold : .regular)
                }
            }
            .font(.callout)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.card)
            .shadow(color: .black.opacity(hovering ? 0.16 : 0.07), radius: hovering ? 5 : 2, y: 1))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .strokeBorder(selected ? Theme.blue : hovering ? Theme.blue.opacity(0.45) : Theme.line, lineWidth: selected ? 2 : 1))
        .onHover { hovering = $0 }
        .overlay(alignment: .top) {
            if targeted { Capsule().fill(Theme.brightOrange).frame(height: 3).offset(y: -5) }
        }
        .contentShape(Rectangle())
        .onTapGesture { ui.itemID = item.id }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { ui.itemID = item.id }
        .draggable(item.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, store.item(id) != nil else { return false }
            store.move(id, to: item.status, before: item.id)
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu {
            ForEach(Status.allCases.filter { $0 != item.status }) { status in
                Button("Move to \(status.label)") { store.move(item.id, to: status) }
            }
            Divider()
            Button("Delete…", role: .destructive) { confirming = true }
        }
        .confirmDelete($confirming, item: item)
    }
}

private struct ItemDetail: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let item: Item
    @ViewState private var confirming = false

    private func field<T>(_ path: WritableKeyPath<Item, T>) -> Binding<T> {
        Binding(get: { (store.item(item.id) ?? item)[keyPath: path] }, set: {
            guard var copy = store.item(item.id) else { return }
            copy[keyPath: path] = $0
            store.update(copy)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Pill(text: store.key(for: item), color: item.status.color).textSelection(.enabled)
                Spacer()
                Button { confirming = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete Task").accessibilityLabel("Delete Task")
                Button { ui.itemID = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Close").accessibilityLabel("Close")
            }
            BidiField(prompt: "Title", text: field(\.title), font: .boldSystemFont(ofSize: 17))
            HStack(spacing: 10) {
                Choice(title: "Status", selection: Binding(get: { item.status }, set: { store.move(item.id, to: $0) }),
                       options: Status.allCases, label: \.label)
                Choice(title: "Priority", selection: field(\.priority), options: Priority.allCases, label: \.label)
                Choice(title: "Type", selection: field(\.kind), options: Kind.allCases, label: \.label)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Spec").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Picker("Spec", selection: field(\.specID)) {
                        Text("None").tag(String?.none)
                        ForEach(store.specs.filter { $0.projectID == item.projectID }) { Text($0.title.bidi).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    if let id = item.specID {
                        Button("Open") { ui.search = ""; ui.specID = id; ui.tab = .specs }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Labels, separated by commas").font(.callout).foregroundStyle(.secondary)
                BidiField(prompt: "For example: design, research", text: field(\.labels)).boxed()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Description").font(.callout).foregroundStyle(.secondary)
                BidiEditor(text: field(\.body), label: "Description").boxedEditor()
            }
            Text("Updated \(item.updated.formatted(.dateTime.day().month().year().hour().minute()))")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(16)
        .confirmDelete($confirming, item: item)
    }
}

private extension View {
    func confirmDelete(_ shown: Binding<Bool>, item: Item) -> some View { modifier(ConfirmDelete(shown: shown, item: item)) }
}

private struct ConfirmDelete: ViewModifier {
    @EnvironmentObject private var store: Store
    @Binding var shown: Bool
    let item: Item
    func body(content: Content) -> some View {
        content.confirmationDialog("Delete the task \"\(item.title.isolated)\"?", isPresented: $shown) {
            Button("Delete Task", role: .destructive) { store.deleteItem(item.id) }
        } message: { Text("You can't undo this.") }
    }
}
