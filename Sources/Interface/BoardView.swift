import Core
import SwiftUI

struct BoardView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.textScale) private var textScale
    let project: Project

    var body: some View {
        let task = store.task(ui.taskID)
        GeometryReader { area in
            HStack(spacing: 0) {
                if task == nil || !ui.isTaskFull { board }
                if let task {
                    let width = TaskPane.shown(ui.taskWidth, textScale: textScale, in: area.size.width)
                    if !ui.isTaskFull { TaskPaneEdge(total: area.size.width) }
                    TaskDetail(task: task, isWide: (ui.isTaskFull ? area.size.width : width) >= 600 * textScale).id(task.id)
                        .frame(width: ui.isTaskFull ? area.size.width : width)
                }
            }
        }
    }

    private var board: some View {
        GeometryReader { area in
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Status.allCases) {
                            ColumnView(status: $0, tasks: store.column($0, in: project.id, matching: ui.search)).id($0)
                        }
                    }
                    .padding(12)
                    .frame(width: max(area.size.width, CGFloat(Status.allCases.count) * 200 * textScale), height: area.size.height)
                }
                // The details take room from the board, which could hide the task they belong to.
                .onChange(of: area.size.width) { showOpenTask(scroller) }
                .onChange(of: ui.taskID, initial: true) { showOpenTask(scroller) }
                .onChange(of: store.task(ui.taskID)?.status) { showOpenTask(scroller) }
            }
        }
    }

    private func showOpenTask(_ scroller: ScrollViewProxy) {
        guard let status = store.task(ui.taskID)?.status else { return }
        // After the board has its new width.
        DispatchQueue.main.async { scroller.scrollTo(status) }
    }
}

private struct ColumnView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let status: Status
    let tasks: [BoardTask]
    @ViewState private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle().fill(status == .inProgress ? Theme.brightOrange : status.color).frame(width: 9, height: 9)
                Text(status.label).textFont(13, weight: .bold).lineLimit(1).fixedSize()
                Pill(text: "\(tasks.count)", color: status.color).monospacedDigit().fixedSize()
                Spacer()
                Button { ui.sheet = .newTask(status, specID: nil) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).help("New task in \(status.label)")
                    .accessibilityLabel("New task in \(status.label)")
            }
            .padding(.horizontal, 4)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(tasks) { CardView(task: $0) }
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
            ui.drop(ids, on: status, in: store)
        } isTargeted: { targeted = $0 }
    }
}

private struct CardView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let task: BoardTask
    @ViewState private var targeted = false
    @ViewState private var confirming = false
    @ViewState private var hovering = false
    private var selected: Bool { ui.taskID == task.id }

    private var reference: some View {
        HStack(spacing: 6) {
            Image(systemName: task.type.icon).foregroundStyle(task.type.color).help(task.type.label)
                .accessibilityLabel(task.type.label)
            Text(store.key(for: task)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            if !task.specIDs.isEmpty { Image(systemName: "doc.text").foregroundStyle(.secondary).help(task.specIDs.count == 1 ? "Linked to a spec" : "Linked to \(task.specIDs.count) specs") }
            let comments = store.comments(on: task.id).count
            if comments > 0 {
                HStack(spacing: 2) { Image(systemName: "text.bubble"); Text("\(comments)").monospacedDigit().fixedSize() }
                    .foregroundStyle(.secondary).help("Comments: \(comments)")
            }
        }
    }

    @ViewBuilder private var priority: some View {
        if task.priority != .medium {
            Text(task.priority.label).foregroundStyle(task.priority.color).lineLimit(1).fixedSize()
                .fontWeight(task.priority == .urgent ? .semibold : .regular)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BidiText(task.title).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .strikethrough(task.status.isClosed).foregroundStyle(task.status.isClosed ? .secondary : .primary)
            if !task.labels.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(task.labels.prefix(3).enumerated()), id: \.offset) { Pill(text: $1, color: Theme.blue) }
                }
            }
            if !task.owners.isEmpty {
                Label { Text(store.ownerNames(of: task)).lineLimit(1) } icon: { Image(systemName: "person") }
                    .calloutFont().foregroundStyle(.secondary)
                    .help("Owners: \(store.ownerNames(of: task))")
            }
            // In a narrow column the priority gets its own line instead of being cut.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { reference; Spacer(minLength: 0); priority }
                VStack(alignment: .leading, spacing: 4) { reference; priority }
            }
            .calloutFont()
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
        .onTapGesture { ui.taskID = task.id }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { ui.taskID = task.id }
        .draggable(task.id)
        .dropDestination(for: String.self) { ids, _ in
            ui.drop(ids, on: task.status, before: task, in: store)
        } isTargeted: { targeted = $0 }
        .contextMenu {
            ForEach(Status.allCases.filter { $0 != task.status }) { status in
                Button("Move to \(status.label)") { ui.attempt { try store.move(task.id, to: status) } }
            }
            Divider()
            Button("Delete…", role: .destructive) { confirming = true }
        }
        .confirmDelete($confirming, task: task)
    }
}

private struct TaskDetail: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.textScale) private var textScale
    let task: BoardTask
    /// There is room for two texts side by side.
    let isWide: Bool
    @ViewState private var confirming = false

    private func field<T>(_ path: WritableKeyPath<BoardTask, T>) -> Binding<T> {
        ui.field(path, of: task, current: { store.task(task.id) }, save: store.update)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Pill(text: store.key(for: task), color: task.status.color).textSelection(.enabled)
                Spacer()
                Button { confirming = true } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete Task").accessibilityLabel("Delete Task")
                let sizeAction = ui.isTaskFull ? "Show Board" : "Fill Window"
                Button { ui.isTaskFull.toggle() } label: {
                    Image(systemName: ui.isTaskFull ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.borderless).help(sizeAction).accessibilityLabel(sizeAction)
                Button { ui.taskID = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Close").accessibilityLabel("Close")
            }
            BidiField(prompt: "Title", text: field(\.title), font: .boldSystemFont(ofSize: 17))
            HStack(spacing: 10) {
                Choice(title: "Status", selection: Binding(get: { task.status }, set: { status in ui.attempt { try store.move(task.id, to: status) } }),
                       options: Status.allCases, label: \.label)
                Choice(title: "Priority", selection: field(\.priority), options: Priority.allCases, label: \.label)
                Choice(title: "Type", selection: field(\.type), options: TaskType.allCases, label: \.label)
            }
            Picker("Section", selection: $ui.taskSection) {
                Text("Details").tag(UI.TaskSection.details)
                Text(commentCount == 0 ? "Comments" : "Comments (\(commentCount))").tag(UI.TaskSection.comments)
                Text("Log").tag(UI.TaskSection.log)
            }
            .pickerStyle(.segmented).labelsHidden()
            switch ui.taskSection {
            case .details: details
            case .comments: CommentsView(task: task)
            case .log: TaskLogView(task: task)
            }
        }
        .padding(16)
        .confirmDelete($confirming, task: task)
    }

    private var commentCount: Int { store.comments(on: task.id).count }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Specs").calloutFont().foregroundStyle(.secondary)
                Spacer()
                Menu("Link") {
                    let specs = store.specs(in: task.projectID)
                    ForEach(specs) { Toggle($0.title.bidi, isOn: isLinked(to: $0)) }
                    if specs.isEmpty { Text("There are no specs yet") }
                }
                .redrawnWithAppearance().fixedSize()
            }
            if task.specIDs.isEmpty {
                Text("None").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 4) { ForEach(task.specIDs.compactMap(store.spec), content: linkedSpec) }
                }
                .frame(height: min(CGFloat(task.specIDs.count) * 22, 88) * textScale)
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("Owners").calloutFont().foregroundStyle(.secondary)
            Text(task.owners.isEmpty ? "None yet. Whoever changes the status becomes an owner." : store.ownerNames(of: task))
                .foregroundStyle(task.owners.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("Labels, separated by commas").calloutFont().foregroundStyle(.secondary)
            LabelsField(labels: field(\.labels)).boxed()
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Description").calloutFont().foregroundStyle(.secondary)
                Spacer()
                MarkdownModePicker(place: .task)
            }
            MarkdownPane(text: field(\.description), label: "Description", place: .task, isStacked: !isWide)
                .clipShape(RoundedRectangle(cornerRadius: 7)).boxedEditor()
        }
        Text("Updated \(task.updated.formatted(.dateTime.day().month().year().hour().minute()))")
            .calloutFont().foregroundStyle(.secondary)
    }

    private func isLinked(to spec: Spec) -> Binding<Bool> {
        let links = field(\.specIDs)
        return Binding(get: { links.wrappedValue.contains(spec.id) }, set: { linked in
            links.wrappedValue = links.wrappedValue.filter { $0 != spec.id } + (linked ? [spec.id] : [])
        })
    }

    private func linkedSpec(_ spec: Spec) -> some View {
        HStack {
            Button { ui.show(spec) } label: {
                HStack {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                    Text(spec.title.bidi).lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open Spec")
            Button { isLinked(to: spec).wrappedValue = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Unlink Spec").accessibilityLabel("Unlink \(spec.title.isolated)")
        }
    }
}

private extension Store {
    /// Each name keeps its own direction, so Hebrew and English names don't change places.
    func ownerNames(of task: BoardTask) -> String { task.owners.map { name(of: $0).isolated }.joined(separator: ", ") }
}

private struct LabelsField: View {
    @Binding var labels: [String]
    @ViewState private var draft = LabelsDraft()

    var body: some View {
        BidiField(prompt: "For example: design, research", text: Binding(
            get: { draft.text(for: labels) }, set: { labels = draft.write($0) }))
    }
}

private extension View {
    func confirmDelete(_ shown: Binding<Bool>, task: BoardTask) -> some View { modifier(ConfirmDelete(shown: shown, task: task)) }
}

private struct ConfirmDelete: ViewModifier {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Binding var shown: Bool
    let task: BoardTask
    func body(content: Content) -> some View {
        content.confirmationDialog("Delete the task \"\(task.title.isolated)\"?", isPresented: $shown) {
            Button("Delete Task", role: .destructive) { ui.attempt { try store.deleteTask(task.id) } }
        } message: { Text("You can't undo this.") }
    }
}
