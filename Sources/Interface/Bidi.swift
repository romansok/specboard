import AppKit
import Core
import SwiftUI

extension String {
    /// Adds an invisible direction mark to each line, so mixed Hebrew and English display in the right order.
    var bidi: String {
        components(separatedBy: "\n")
            .map { (Markdown.isRTL($0) ?? false ? "\u{200F}" : "\u{200E}") + $0 }
            .joined(separator: "\n")
    }

    /// For use inside a sentence: keeps the text's own direction from reordering the words around it.
    var isolated: String { (Markdown.isRTL(self) ?? false ? "\u{2067}" : "\u{2066}") + self + "\u{2069}" }
}

/// Full-width text that aligns to the side its language starts from.
struct BidiText: View {
    private let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        let rtl = Markdown.isRTL(text) ?? false
        Text(text.bidi)
            .multilineTextAlignment(rtl ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
    }
}

/// Plain-text Markdown editor that sets direction and alignment line by line while typing.
struct BidiEditor: NSViewRepresentable {
    @Binding var text: String
    var label: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = NSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        // Typographic substitutions would corrupt Markdown and code.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 10, height: 12)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel(label)
        view.string = text
        context.coordinator.scale = context.environment.textScale
        context.coordinator.style(view)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, !view.hasMarkedText() else { return }
        if context.coordinator.scale != context.environment.textScale {
            context.coordinator.scale = context.environment.textScale
            context.coordinator.style(view)
        }
        if view.string != text { view.replaceChangedPart(with: text) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BidiEditor
        var scale: CGFloat = 1
        init(_ parent: BidiEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if !view.hasMarkedText() { style(view) }
            parent.text = view.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            setTypingAttributes(view)
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), view.selectedRange().length == 0 else { return false }
            let string = view.string as NSString
            let caret = view.selectedRange().location
            let line = string.lineRange(for: NSRange(location: caret, length: 0))
            let before = NSRange(location: line.location, length: caret - line.location)
            guard let next = Markdown.continuation(of: string.substring(with: before)) else { return false }
            if next.isEmpty { view.insertText("", replacementRange: before) }
            else { view.insertText("\n" + next, replacementRange: view.selectedRange()) }
            return true
        }

        private func attributes(_ line: String, rtl: Bool, code: Bool) -> [NSAttributedString.Key: Any] {
            let paragraph = NSMutableParagraphStyle()
            paragraph.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            paragraph.alignment = rtl ? .right : .left
            paragraph.lineSpacing = 4
            let hashes = line.prefix { $0 == "#" }.count
            let heading = !code && (1...6).contains(hashes) && line.dropFirst(hashes).first == " "
            let font: NSFont = code ? .monospacedSystemFont(ofSize: 13 * scale, weight: .regular)
                : heading ? .boldSystemFont(ofSize: [20, 17, 15, 14, 14, 14][hashes - 1] * scale) : .systemFont(ofSize: 14 * scale)
            return [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        }

        func style(_ view: NSTextView) {
            guard let storage = view.textStorage else { return }
            var location = 0, code = false
            storage.beginEditing()
            for (line, rtl) in zip(view.string.components(separatedBy: "\n"), Markdown.directions(view.string)) {
                let fence = line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
                let length = (line as NSString).length
                let range = NSRange(location: location, length: min(length + 1, storage.length - location))
                storage.setAttributes(attributes(line, rtl: rtl, code: code || fence), range: range)
                if fence { code.toggle() }
                location += length + 1
            }
            storage.endEditing()
            setTypingAttributes(view)
        }

        /// Keeps the caret on the correct side on an empty line.
        private func setTypingAttributes(_ view: NSTextView) {
            let before = (view.string as NSString).substring(to: view.selectedRange().location)
            let index = before.components(separatedBy: "\n").count - 1
            let lines = view.string.components(separatedBy: "\n")
            let directions = Markdown.directions(view.string)
            guard lines.indices.contains(index) else { return }
            let fences = lines[..<index].filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.count
            view.typingAttributes = attributes(lines[index], rtl: directions[index], code: fences % 2 == 1)
        }
    }
}

/// Title field whose direction and alignment follow its content while typing.
/// SwiftUI's TextField keeps Hebrew on the left, so this wraps NSTextField.
struct BidiField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    var font: NSFont = .systemFont(ofSize: 13)
    var autofocus = false
    var onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = scaledFont(context)
        field.autofocus = autofocus
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if field.stringValue != text, !composing { field.stringValue = text }
        let font = scaledFont(context)
        if field.font != font, !composing { field.font = font }
        field.applyDirection()
    }

    private func scaledFont(_ context: Context) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: font.pointSize * context.environment.textScale) ?? font
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return CGSize(width: width, height: field.cell?.cellSize(forBounds: bounds).height ?? 20)
    }

    final class Field: NSTextField {
        var autofocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard autofocus else { return }
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }
        }

        override func becomeFirstResponder() -> Bool {
            defer { applyDirection() }
            return super.becomeFirstResponder()
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            applyDirection()
        }

        /// While editing, the shared field editor draws the text, so only it is changed:
        /// setting these on the field itself would end the editing in the middle of a word.
        func applyDirection() {
            let rtl = Markdown.isRTL(stringValue) ?? false
            let direction: NSWritingDirection = rtl ? .rightToLeft : .leftToRight
            let side: NSTextAlignment = rtl ? .right : .left
            if let editor = currentEditor() as? NSTextView {
                guard !editor.hasMarkedText() else { return }
                if editor.baseWritingDirection != direction { editor.baseWritingDirection = direction }
                if editor.alignment != side { editor.alignment = side }
            } else {
                if baseWritingDirection != direction { baseWritingDirection = direction }
                if alignment != side { alignment = side }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BidiField
        init(_ parent: BidiField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let submit = parent.onSubmit else { return false }
            submit()
            return true
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? Field else { return }
            // A title is one logical line, so pasted line breaks become spaces.
            if field.stringValue.contains(where: \.isNewline) {
                field.stringValue = field.stringValue.split(whereSeparator: \.isNewline).joined(separator: " ")
            }
            field.applyDirection()
            parent.text = field.stringValue
        }
    }
}

extension NSTextView {
    /// Applies text that changed elsewhere, such as through the API, as a normal edit of only the part that differs.
    /// Undo keeps working, and the insertion point stays where the user is typing.
    func replaceChangedPart(with text: String) {
        let old = string as NSString, new = text as NSString
        let shared = min(old.length, new.length)
        var start = 0
        while start < shared, old.character(at: start) == new.character(at: start) { start += 1 }
        var tail = 0
        while tail < shared - start, old.character(at: old.length - 1 - tail) == new.character(at: new.length - 1 - tail) { tail += 1 }
        // Never cut an emoji in half.
        if start > 0, UTF16.isLeadSurrogate(old.character(at: start - 1)) { start -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(old.character(at: old.length - tail)) { tail -= 1 }
        let range = NSRange(location: start, length: old.length - start - tail)
        let part = new.substring(with: NSRange(location: start, length: new.length - start - tail))

        // Worked out before the edit: `old` is a live view of the text and changes with it.
        let selection = selectedRange(), growth = new.length - old.length
        func moved(_ place: Int) -> Int {
            place <= range.location ? place : place >= NSMaxRange(range) ? place + growth : range.location
        }
        let from = moved(selection.location), to = moved(NSMaxRange(selection))
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: part) else { return }
        textStorage?.replaceCharacters(in: range, with: part)
        didChangeText()
        breakUndoCoalescing()
        setSelectedRange(NSRange(location: from, length: max(0, to - from)))
    }
}
