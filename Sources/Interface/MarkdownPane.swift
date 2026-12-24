import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

/// How a Markdown text is shown. One choice for specs and agents, kept between launches.
enum MarkdownMode: String {
    case write, split, read
    /// Where the choice is saved. The name is from before there were agents.
    static let key = "specMode"
}

struct MarkdownModePicker: View {
    @AppStorage(MarkdownMode.key) private var mode = MarkdownMode.split

    var body: some View {
        Picker("View", selection: $mode) {
            Text("Write").tag(MarkdownMode.write)
            Text("Split").tag(MarkdownMode.split)
            Text("Read").tag(MarkdownMode.read)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

/// Edits and shows a Markdown text, side by side or one at a time.
struct MarkdownPane: View {
    @AppStorage(MarkdownMode.key) private var mode = MarkdownMode.split
    @Binding var text: String
    let label: String

    var body: some View {
        HStack(spacing: 0) {
            if mode != .read { BidiEditor(text: $text, label: label).frame(maxWidth: .infinity) }
            if mode == .split { Divider() }
            if mode != .write {
                MarkdownView(source: text) { line in text = Markdown.toggle(text, line: line) }.frame(maxWidth: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
        .background(Theme.page)
    }
}

/// The menu items that take a document out of the app.
struct MarkdownExportButtons: View {
    @EnvironmentObject private var ui: UI
    let document: MarkdownDocument
    /// How the log names the document.
    let logName: String

    var body: some View {
        Button("Copy as Markdown") { NSPasteboard.general.copy(document.markdown) }
        Button("Export as Markdown…", action: export)
    }

    private func export() {
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = document.fileName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ui.attempt(failure: "The export failed") {
            try document.markdown.write(to: url, atomically: true, encoding: .utf8)
            ui.log.info("\(Actor.adminName): \(logName) exported")
        }
    }
}
