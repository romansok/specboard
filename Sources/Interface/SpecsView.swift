import Core
import SwiftUI

struct SpecsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let project: Project

    var body: some View {
        let specs = store.specs(in: project.id)
        if !specs.isEmpty {
            RecordBrowser(all: specs, matching: store.specs(in: project.id, matching: ui.search), chosenID: $ui.specID, prompt: "Choose a spec from the list") { spec in
                BidiText(spec.title).lineLimit(2)
                Pill(text: spec.status.label, color: spec.status.color)
            } editor: { SpecEditor(spec: $0) }
        } else {
            ContentUnavailableView {
                Label("No specs yet", systemImage: "doc.text")
            } description: {
                Text("A new spec starts from a template: goal, requirements, plan and success criteria.")
            } actions: {
                Button("New Spec") { ui.addSpec(to: project.id, in: store) }.buttonFont().buttonStyle(.borderedProminent).tint(Theme.action)
                Button("Import Specs…") { ui.chooseSpecs(for: project.id) }.buttonFont()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SpecEditor: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.textScale) private var textScale
    @ViewState private var confirming = false
    let spec: Spec

    private func field<T>(_ path: WritableKeyPath<Spec, T>) -> Binding<T> {
        ui.field(path, of: spec, current: { store.spec(spec.id) }, save: store.update)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BidiField(prompt: "Spec name", text: field(\.title), font: .boldSystemFont(ofSize: 17))
                Picker("Status", selection: field(\.status)) {
                    ForEach(SpecStatus.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().fixedSize().redrawnWithAppearance()
                MarkdownModePicker()
                Menu {
                    MarkdownExportButtons(document: spec, logName: "Spec \(spec.id)")
                    Divider()
                    Button("Delete…", role: .destructive) { confirming = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
            }
            .padding(12)
            Divider()
            MarkdownPane(text: field(\.body), label: "Spec content")
            Divider()
            linkedTasks
        }
        .confirmationDialog("Delete the spec \"\(spec.title.isolated)\"?", isPresented: $confirming) {
            Button("Delete Spec", role: .destructive) { ui.attempt { try store.deleteSpec(spec.id) } }
        } message: { Text("You can't undo this. Linked tasks will stay on the board.") }
    }

    private var linkedTasks: some View {
        let tasks = store.tasks(linkedTo: spec.id), progress = TaskProgress(of: tasks)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Linked tasks").textFont(13, weight: .bold)
                if progress.total > 0 {
                    Text("\(progress.done) of \(progress.total) done").foregroundStyle(.secondary)
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .frame(width: 120).accessibilityHidden(true)
                }
                Spacer()
                linkMenu
                Button { ui.sheet = .newTask(.todo, specID: spec.id) } label: { Label("Add Task", systemImage: "plus") }.buttonFont()
            }
            if !tasks.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(tasks, content: linkedTask)
                    }
                }
                .frame(height: min(CGFloat(tasks.count) * 22, 110) * textScale)
            }
        }
        .padding(12)
    }

    /// The project's tasks as on the board. The checked ones are linked.
    private var linkMenu: some View {
        Menu("Link") {
            ForEach(Status.allCases) { status in
                let tasks = store.column(status, in: spec.projectID)
                if !tasks.isEmpty {
                    Section(status.label) {
                        ForEach(tasks) { task in
                            Toggle("\(store.key(for: task)) \(task.title.isolated)", isOn: ui.isLinked(task, to: spec, in: store))
                        }
                    }
                }
            }
            if !store.tasks.contains(where: { $0.projectID == spec.projectID }) { Text("There are no tasks yet") }
        }
        .redrawnWithAppearance().fixedSize().help("Link existing tasks")
    }

    private func linkedTask(_ task: BoardTask) -> some View {
        HStack {
            Button { ui.show(task) } label: {
                HStack {
                    Image(systemName: task.type.icon).foregroundStyle(task.type.color)
                    Text(store.key(for: task)).foregroundStyle(.secondary)
                    Text(task.title.bidi).lineLimit(1)
                    Spacer()
                    Text(task.status.label).foregroundStyle(task.status.color)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open Task")
            Button { ui.isLinked(task, to: spec, in: store).wrappedValue = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Unlink Task").accessibilityLabel("Unlink \(task.title.isolated)")
        }
    }
}
