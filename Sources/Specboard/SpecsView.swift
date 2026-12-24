import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

struct SpecsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    let project: Project

    private var specs: [Spec] {
        let query = ui.search.trimmingCharacters(in: .whitespaces)
        return store.specs.filter {
            $0.projectID == project.id && (query.isEmpty || "\($0.title) \($0.body)".localizedCaseInsensitiveContains(query))
        }
    }

    /// The chosen spec, or the first one, so the editor is never empty while specs exist.
    private var selected: Spec? {
        store.specs.first { $0.id == ui.specID && $0.projectID == project.id } ?? specs.first
    }

    var body: some View {
        let selected = selected
        if store.specs.contains(where: { $0.projectID == project.id }) {
            HStack(spacing: 0) {
                List(specs, selection: Binding(get: { selected?.id }, set: { if let id = $0 { ui.specID = id } })) { spec in
                    VStack(alignment: .leading, spacing: 3) {
                        BidiText(spec.title).lineLimit(2)
                        Pill(text: spec.status.label, color: spec.status.color)
                    }
                    .padding(.vertical, 4)
                }
                .scrollContentBackground(.hidden)
                .frame(width: 210)
                .overlay { if specs.isEmpty { Text("No results").foregroundStyle(.secondary) } }
                Divider()
                if let spec = selected {
                    SpecEditor(spec: spec).id(spec.id)
                } else {
                    Text("Choose a spec from the list").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView {
                Label("No specs yet", systemImage: "doc.text")
            } description: {
                Text("A new spec starts from a template: goal, requirements, plan and success criteria.")
            } actions: {
                Button("New Spec") { ui.specID = store.addSpec(projectID: project.id)?.id }.buttonStyle(.borderedProminent).tint(Theme.action)
                Button("Import Specs…") { ui.chooseSpecs(for: project.id) }
            }
        }
    }
}

private struct SpecEditor: View {
    enum Mode: String { case write, split, read }
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @AppStorage("specMode") private var mode = Mode.split
    @ViewState private var confirming = false
    let spec: Spec

    private func field<T>(_ path: WritableKeyPath<Spec, T>) -> Binding<T> {
        Binding(get: { (store.spec(spec.id) ?? spec)[keyPath: path] }, set: {
            guard var copy = store.spec(spec.id) else { return }
            copy[keyPath: path] = $0
            store.update(copy)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BidiField(prompt: "Spec name", text: field(\.title), font: .boldSystemFont(ofSize: 17))
                Picker("Status", selection: field(\.status)) {
                    ForEach(SpecStatus.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden().fixedSize()
                Picker("View", selection: $mode) {
                    Text("Write").tag(Mode.write)
                    Text("Split").tag(Mode.split)
                    Text("Read").tag(Mode.read)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Menu {
                    Button("Copy as Markdown") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(markdown, forType: .string)
                    }
                    Button("Export as Markdown…", action: export)
                    Divider()
                    Button("Delete…", role: .destructive) { confirming = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
            }
            .padding(12)
            Divider()
            HStack(spacing: 0) {
                if mode != .read { BidiEditor(text: field(\.body), label: "Spec content").frame(maxWidth: .infinity) }
                if mode == .split { Divider() }
                if mode != .write {
                    MarkdownView(source: spec.body) { line in
                        field(\.body).wrappedValue = Markdown.toggle(spec.body, line: line)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .background(Theme.page)
            Divider()
            linkedItems
        }
        .confirmationDialog("Delete the spec \"\(spec.title.isolated)\"?", isPresented: $confirming) {
            Button("Delete Spec", role: .destructive) { store.deleteSpec(spec.id) }
        } message: { Text("You can't undo this. Linked tasks will stay on the board.") }
    }

    private var linkedItems: some View {
        let items = store.items.filter { $0.specID == spec.id }.sorted { $0.number < $1.number }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Linked tasks").font(.headline)
                if !items.isEmpty {
                    Text("\(items.filter { $0.status == .done }.count) of \(items.count) done").foregroundStyle(.secondary)
                    ProgressView(value: Double(items.filter { $0.status == .done }.count), total: Double(items.count))
                        .frame(width: 120).accessibilityHidden(true)
                }
                Spacer()
                Button { ui.sheet = .newItem(.todo, specID: spec.id) } label: { Label("Add Task", systemImage: "plus") }
            }
            if !items.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(items) { item in
                            Button { ui.search = ""; ui.itemID = item.id; ui.tab = .board } label: {
                                HStack {
                                    Image(systemName: item.kind.icon).foregroundStyle(item.kind.color)
                                    Text(store.key(for: item)).foregroundStyle(.secondary)
                                    Text(item.title.bidi).lineLimit(1)
                                    Spacer()
                                    Text(item.status.label).foregroundStyle(item.status.color)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(CGFloat(items.count) * 22, 110))
            }
        }
        .padding(12)
    }

    private var markdown: String { "# \(spec.title)\n\n\(spec.body)\n" }

    private func export() {
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = spec.title.replacingOccurrences(of: "/", with: "-") + ".md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try markdown.write(to: url, atomically: true, encoding: .utf8) }
        catch { store.errorMessage = "The export failed: \(error.localizedDescription)" }
    }
}
