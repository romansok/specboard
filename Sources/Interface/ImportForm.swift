import Core
import SwiftUI

/// Shows what was found before anything is added.
struct ImportForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let urls: [URL]
    @ViewState var projectID: String
    @ViewState private var reachedLimit = false
    /// Nil until the files are read.
    @ViewState private var selection: ImportSelection?

    private var files: [SpecImport.File] { selection?.files ?? [] }
    private var chosen: [SpecImport.File] { selection?.chosen ?? [] }

    private var existingTitles: Set<String> { Set(store.specs(in: projectID).map(\.title)) }

    private func select(from files: [SpecImport.File]) {
        selection = ImportSelection(files: files, existingTitles: existingTitles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import Specs").font(.title2.bold())
            Picker("Project", selection: $projectID) {
                ForEach(store.projects) { Text($0.name.bidi).tag($0.id) }
            }
            .onChange(of: projectID) { if selection != nil { select(from: files) } }
            .onChange(of: store.specs) { selection?.existingTitles = existingTitles }

            if selection == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading files…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                Text("There are no .md files here.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(chosen.count) of \(files.count) selected").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Select All") { selection?.chooseAll(true) }
                    Button("Select None") { selection?.chooseAll(false) }
                }
                .controlSize(.small)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { row($0); Divider() }
                    }
                }
                .frame(maxHeight: .infinity)
                .boxedEditor()
                if reachedLimit {
                    Text("Only the first \(SpecImport.maxFiles) files are shown. Choose a smaller folder for the rest.")
                        .font(.callout).foregroundStyle(Theme.orange)
                }
            }
            FormButtons(action: chosen.count == 1 ? "Import 1 Spec" : "Import \(chosen.count) Specs", disabled: chosen.isEmpty, submit: submit)
        }
        // Fixed size: a sheet that grows after the files load can push its top out of view.
        .padding(20).frame(width: 520, height: 500)
        .task {
            let urls = urls
            let work = Task.detached { SpecImport.scan(urls) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            reachedLimit = result.reachedLimit
            select(from: result.files)
        }
    }

    private func row(_ file: SpecImport.File) -> some View {
        Toggle(isOn: Binding(get: { selection?.isChosen(file) ?? false }, set: { selection?.choose(file, $0) })) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.title.bidi).lineLimit(1).truncationMode(.middle)
                    Text(file.location.isolated).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
                Spacer()
                if let problem = file.problem { Pill(text: problem, color: Theme.red) }
                else if selection?.isNew(file) == false { Pill(text: "Already in project", color: Theme.orange) }
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .disabled(file.body == nil)
        .padding(.horizontal, 10).frame(height: 46)
    }

    private func submit() {
        let new = ui.attempt { try store.importSpecs(chosen, into: projectID) }
        dismiss()
        guard let first = new?.first else { return }
        ui.show(first)
    }
}
