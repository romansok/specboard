import Core
import SwiftUI

/// Asks for a name, new or changed. A name that can't be used is explained here, and the form stays open.
struct NameForm<More: View>: View {
    @EnvironmentObject private var ui: UI
    @Environment(\.dismiss) private var dismiss
    let title: String
    let explanation: String?
    let prompt: String
    let action: String
    let save: (String) throws -> Void
    /// More fields. They get what to do when Return is pressed.
    let more: (@escaping () -> Void) -> More
    @ViewState private var name: String
    @ViewState private var problem: String?

    init(title: String, explanation: String?, prompt: String, action: String, currentName: String = "", save: @escaping (String) throws -> Void,
         @ViewBuilder more: @escaping (_ submit: @escaping () -> Void) -> More) {
        (self.title, self.explanation, self.prompt, self.action, self.save, self.more) = (title, explanation, prompt, action, save, more)
        _name = ViewState(initialValue: currentName)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold())
            if let explanation { Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                BidiField(prompt: prompt, text: $name, autofocus: true, onSubmit: submit).boxed()
            }
            more(submit)
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            FormButtons(action: action, disabled: trimmed.isEmpty, submit: submit)
        }
        .padding(20).frame(width: 400)
        .onChange(of: name) { problem = nil }
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        do {
            try save(trimmed)
            dismiss()
        } catch let error as StoreError {
            problem = error.localizedDescription
        } catch {
            ui.attempt { throw error }
            dismiss()
        }
    }
}

extension NameForm where More == EmptyView {
    init(title: String, explanation: String?, prompt: String, action: String, currentName: String = "", save: @escaping (String) throws -> Void) {
        self.init(title: title, explanation: explanation, prompt: prompt, action: action, currentName: currentName, save: save) { _ in EmptyView() }
    }
}
