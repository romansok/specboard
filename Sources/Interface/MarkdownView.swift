import Core
import SwiftUI

struct MarkdownView: View {
    let source: String
    let onToggle: (Int) -> Void

    var body: some View {
        ScrollView { MarkdownBlocks(source: source, onToggle: onToggle).padding(16) }
    }
}

/// The formatted text itself, as tall as it needs to be.
struct MarkdownBlocks: View {
    let source: String
    /// Nil when the text can't be changed, so checkboxes only show their state.
    let onToggle: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownLayout.rows(of: source).enumerated()), id: \.offset) { _, row in
                BlockView(block: row.block, onToggle: onToggle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, row.rtl ? .rightToLeft : .leftToRight)
            }
        }
        .textSelection(.enabled)
    }
}

/// Decides which side each block of a document starts from.
enum MarkdownLayout {
    /// Adjacent Hebrew and English lines become separate paragraphs, so each aligns to its own side.
    private static func splitByDirection(_ block: Block) -> [Block] {
        guard case .paragraph(let text) = block else { return [block] }
        var groups: [(rtl: Bool, lines: [String])] = []
        for line in text.components(separatedBy: "\n") {
            let rtl = Markdown.isRTL(line) ?? groups.last?.rtl ?? true
            if groups.last?.rtl == rtl { groups[groups.count - 1].lines.append(line) }
            else { groups.append((rtl, [line])) }
        }
        return groups.map { .paragraph($0.lines.joined(separator: "\n")) }
    }

    /// Bold, links and code inside a paragraph, with each line starting from its own side.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let lines = text.components(separatedBy: "\n").map { line in
            let rtl = Markdown.isRTL(line) ?? true
            // The marks go in after parsing, so they cannot interfere with ** and other syntax.
            return AttributedString(rtl ? "\u{200F}" : "\u{200E}")
                + isolatingCode((try? AttributedString(markdown: line, options: options)) ?? AttributedString(line), inRTL: rtl)
        }
        return lines.dropFirst().reduce(lines[0]) { $0 + AttributedString("\n") + $1 }
    }

    /// Code keeps its own direction. Otherwise signs at its edges, or where it wraps, move to the wrong side in a Hebrew sentence.
    /// Code in the direction of its line needs no marks, so it copies unchanged.
    private static func isolatingCode(_ line: AttributedString, inRTL lineIsRTL: Bool) -> AttributedString {
        line.runs.reduce(into: AttributedString()) { result, run in
            let part = AttributedString(line[run.range])
            guard run.inlinePresentationIntent?.contains(.code) == true else { return result += part }
            let rtl = Markdown.isRTL(String(part.characters)) ?? false
            guard rtl != lineIsRTL else { return result += part }
            result += AttributedString(rtl ? "\u{2067}" : "\u{2066}") + part + AttributedString("\u{2069}")
        }
    }

    static func rows(of source: String) -> [(block: Block, rtl: Bool)] {
        var previous = true
        var rows: [(block: Block, rtl: Bool)] = Markdown.parse(source).flatMap(splitByDirection).map { block in
            let text: String
            switch block {
            case .code, .diagram: return (block, false)
            case .rule: return (block, previous)
            case .heading(_, let t), .paragraph(let t), .quote(let t): text = t
            case .bullet(_, _, let t), .check(_, _, let t, _): text = t
            case .table(let rows): text = rows.flatMap { $0 }.joined(separator: " ")
            }
            previous = Markdown.isRTL(text) ?? previous
            return (block, previous)
        }
        // A list keeps all its markers on one side, even when some items are in English.
        var start = 0
        while start < rows.count {
            var end = start
            while end < rows.count, rows[end].block.isListItem { end += 1 }
            if rows[start..<end].contains(where: \.rtl) { for i in start..<end { rows[i].rtl = true } }
            start = max(end, start + 1)
        }
        return rows
    }
}

private extension Block {
    var isListItem: Bool {
        switch self {
        case .bullet, .check: true
        default: false
        }
    }
}

extension String {
    /// Keeps code lines left to right. Only lines with Hebrew get a mark, so other code copies unchanged.
    var codeBidi: String {
        components(separatedBy: "\n").map { Markdown.isRTL($0) == true ? "\u{200E}" + $0 : $0 }.joined(separator: "\n")
    }
}

struct CodeBlock: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(text.codeBidi).textFont(13, design: .monospaced).padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.column, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct BlockView: View {
    let block: Block
    let onToggle: ((Int) -> Void)?

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inline(text).textFont([24, 19, 16, 14, 14, 14][level - 1], weight: .bold)
                .foregroundStyle(level <= 2 ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(.primary)).padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            inline(text).lineSpacing(4)
        case .bullet(let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).foregroundStyle(Theme.orange)
                inline(text)
            }
            .padding(.leading, CGFloat(indent) * 20)
        case .check(let indent, let done, let text, let line):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { onToggle?(line) } label: {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .foregroundStyle(done ? Theme.blue : .secondary)
                }
                .buttonStyle(.plain).allowsHitTesting(onToggle != nil)
                .accessibilityLabel(text)
                .accessibilityValue(done ? "Checked" : "Not checked")
                inline(text).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
            }
            .padding(.leading, CGFloat(indent) * 20)
        case .code(let text):
            CodeBlock(text: text)
        case .diagram(let source):
            DiagramView(source: source)
        case .quote(let text):
            inline(text).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.brightOrange).frame(width: 3) }
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { n, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            inline(cell).fontWeight(n == 0 ? .semibold : .regular)
                        }
                    }
                    if n == 0 { Divider() }
                }
            }
        case .rule:
            Divider()
        }
    }

    private func inline(_ text: String) -> Text { Text(MarkdownLayout.inline(text)) }
}
