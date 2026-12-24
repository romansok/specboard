import Core
import Foundation

/// A project being created or renamed in `ProjectForm`.
struct ProjectDraft {
    var name = ""
    /// Follows the name until the person writes a key.
    private(set) var key = ""
    private var keyEdited = false

    init(name: String = "") { self.name = name }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    mutating func write(key text: String) {
        keyEdited = true
        key = Project.normalizedKey(text)
    }

    @MainActor
    mutating func suggestKey(from store: Store) {
        if !keyEdited { key = store.suggestedKey(for: name) }
    }

    /// Why the key can't be used, or nil. Nothing is shown before there is a name.
    @MainActor
    func keyProblem(in store: Store) -> String? {
        if trimmedName.isEmpty { return nil }
        if key.isEmpty { return "Enter a short key in English letters, such as WEB." }
        return store.isKeyAvailable(key) ? nil : "The key \(key) is already in use."
    }
}

/// Which of the files found are going to be imported.
struct ImportSelection {
    let files: [SpecImport.File]
    /// Titles that are already in the project. Those files start unchecked.
    var existingTitles: Set<String>
    /// Only the checkboxes the person changed; the rest follow `isNew`.
    private var choices: [String: Bool] = [:]

    init(files: [SpecImport.File], existingTitles: Set<String>) {
        (self.files, self.existingTitles) = (files, existingTitles)
    }

    var chosen: [SpecImport.File] { files.filter(isChosen) }

    func isNew(_ file: SpecImport.File) -> Bool { !existingTitles.contains(file.title) }
    func isChosen(_ file: SpecImport.File) -> Bool { file.body != nil && (choices[file.id] ?? isNew(file)) }

    mutating func choose(_ file: SpecImport.File, _ on: Bool) { choices[file.id] = on }
    mutating func chooseAll(_ on: Bool) { files.forEach { choose($0, on) } }
}

/// Labels while they are typed. Keeps the text as it was written, so a comma or space at the end
/// isn't removed before the next label.
struct LabelsDraft {
    private var typed: String?

    /// Labels that were changed elsewhere replace what was typed.
    func text(for labels: [String]) -> String {
        if let typed, BoardTask.labels(from: typed) == labels { return typed }
        return labels.joined(separator: ", ")
    }

    mutating func write(_ text: String) -> [String] {
        typed = text
        return BoardTask.labels(from: text)
    }
}
