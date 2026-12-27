import SwiftUI

/// A list of a project's records next to an editor for the chosen one.
struct RecordBrowser<Record: Identifiable, Row: View, Editor: View>: View where Record.ID == String {
    let all: [Record]
    /// Those that match the search.
    let matching: [Record]
    @Binding var chosenID: String?
    /// Shown when nothing can be chosen, because the search has no results.
    let prompt: String
    @ViewBuilder let row: (Record) -> Row
    @ViewBuilder let editor: (Record) -> Editor

    /// The chosen record, or the first one, so the editor is never empty while there is something to show.
    private var selected: Record? { all.first { $0.id == chosenID } ?? matching.first }

    var body: some View {
        let selected = selected
        HStack(spacing: 0) {
            List(matching, selection: Binding(get: { selected?.id }, set: { if let id = $0 { chosenID = id } })) { record in
                VStack(alignment: .leading, spacing: 3) { Group { row(record) }.listFont() }.padding(.vertical, 4)
            }
            .scrollContentBackground(.hidden)
            .paneWidth(210)
            .overlay { if matching.isEmpty { Text("No results").foregroundStyle(.secondary) } }
            Divider()
            if let selected {
                editor(selected).id(selected.id)
            } else {
                Text(prompt).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
