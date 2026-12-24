import Core
import SwiftUI

/// Shows what was found before anything is added.
struct ImportForm: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let urls: [URL]
    @ViewState var projectID: String
    @ViewState private var result: SpecImport.Result?
    /// Only the checkboxes the user changed; the rest follow `isNew`.
    @ViewState private var choices: [String: Bool] = [:]

    private var files: [SpecImport.File] { result?.files ?? [] }
    private var chosen: [SpecImport.File] { files.filter(isChosen) }

    private func isNew(_ file: SpecImport.File) -> Bool {
        !store.specs.contains { $0.projectID == projectID && $0.title == file.title }
    }
    private func isChosen(_ file: SpecImport.File) -> Bool {
        file.body != nil && (choices[file.id] ?? isNew(file))
    }
    private func setAll(_ on: Bool) {
        choices = Dictionary(uniqueKeysWithValues: files.map { ($0.id, on) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import Specs").font(.title2.bold())
            Picker("Project", selection: $projectID) {
                ForEach(store.projects) { Text($0.name.bidi).tag($0.id) }
            }
            .onChange(of: projectID) { choices = [:] }

            if result == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading files…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                Text("There are no .md files here.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(chosen.count) of \(files.count) selected").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Select All") { setAll(true) }
                    Button("Select None") { setAll(false) }
                }
                .controlSize(.small)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { row($0); Divider() }
                    }
                }
                .frame(maxHeight: .infinity)
                .boxedEditor()
                if result?.reachedLimit == true {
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
            result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        }
    }

    private func row(_ file: SpecImport.File) -> some View {
        Toggle(isOn: Binding(get: { isChosen(file) }, set: { choices[file.id] = $0 })) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.title.bidi).lineLimit(1).truncationMode(.middle)
                    Text(file.location.isolated).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
                Spacer()
                if let problem = file.problem { Pill(text: problem, color: Theme.red) }
                else if !isNew(file) { Pill(text: "Already in project", color: Theme.orange) }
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
        ui.projectID = projectID
        ui.tab = .specs
        ui.search = ""
        ui.specID = first.id
    }
}
