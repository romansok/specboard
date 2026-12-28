import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

/// How a Markdown text is shown. The choice is kept between launches.
enum MarkdownMode: String {
    case write, split, read

    /// Specs and agents share one choice. Tasks have their own, since there is less room for their text.
    enum Place {
        case document, task
        /// The name for documents is from before there were agents.
        var key: String { self == .task ? "taskMode" : "specMode" }
        var normal: MarkdownMode { self == .task ? .write : .split }
        var saved: AppStorage<MarkdownMode> { AppStorage(wrappedValue: normal, key) }
    }
}

struct MarkdownModePicker: View {
    @AppStorage private var mode: MarkdownMode

    init(place: MarkdownMode.Place = .document) { _mode = place.saved }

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
    @AppStorage private var mode: MarkdownMode
    @Binding private var text: String
    private let label: String
    private let isStacked: Bool

    /// Stacked puts the two texts one above the other, for a narrow place.
    init(text: Binding<String>, label: String, place: MarkdownMode.Place = .document, isStacked: Bool = false) {
        (_mode, _text, self.label, self.isStacked) = (place.saved, text, label, isStacked)
    }

    var body: some View {
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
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
