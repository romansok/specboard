import Foundation

/// The subset of Markdown that specs need, split into blocks for display.
public enum Block: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet(indent: Int, marker: String, text: String)
    case check(indent: Int, done: Bool, text: String, line: Int)
    case code(String)
    /// The code of a Mermaid diagram.
    case diagram(String)
    case quote(String)
    case table([[String]])
    case rule
}

public enum Markdown {
    public static func parse(_ source: String) -> [Block] {
        var parser = BlockParser(source)
        return parser.parse()
    }

    static func checkbox(_ line: String) -> (done: Bool, text: String)? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard let m = text.range(of: #"^[-*+] \[[ xX]\]"#, options: .regularExpression) else { return nil }
        return (!text[m].contains("[ ]"), text[m.upperBound...].trimmingCharacters(in: .whitespaces))
    }

    /// Flips the checkbox on one source line.
    public static func toggle(_ source: String, line: Int) -> String {
        var lines = source.components(separatedBy: "\n")
        guard lines.indices.contains(line), let box = checkbox(lines[line]),
              let r = lines[line].range(of: #"\[[ xX]\]"#, options: .regularExpression) else { return source }
        lines[line].replaceSubrange(r, with: box.done ? "[ ]" : "[x]")
        return lines.joined(separator: "\n")
    }

    /// Reading direction of one line, or nil when it has no letters.
    ///
    /// The standard rule looks only at the first letter, which gets Hebrew lines that open with an
    /// English term, such as API, wrong. Here a line is also RTL when at least a third of its words are.
    public static func isRTL(_ line: String) -> Bool? {
        let text = line
            .replacingOccurrences(of: #"^\s*[-*+] \[[xX]\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"`[^`]*`"#, with: " ", options: .regularExpression)
        var first: Bool?
        var rtl = 0, ltr = 0
        for word in text.split(whereSeparator: \.isWhitespace) {
            guard let letter = word.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else { continue }
            let isRTL = (0x0590...0x08FF).contains(letter.value) || (0xFB1D...0xFEFC).contains(letter.value)
            if first == nil { first = isRTL }
            if isRTL { rtl += 1 } else { ltr += 1 }
        }
        guard let first else { return nil }
        return first || rtl * 3 >= rtl + ltr
    }

    /// Direction of every source line. Code is LTR. Lines without letters follow the line above, or the first text when nothing is above.
    public static func directions(_ source: String) -> [Bool] {
        let lines = source.components(separatedBy: "\n")
        var previous = lines.lazy.compactMap(isRTL).first ?? false, inCode = false
        return lines.map { line in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); return false }
            if inCode { return false }
            previous = isRTL(line) ?? previous
            return previous
        }
    }

    /// Start of the next line when Return is pressed inside a list; "" ends the list, nil means not a list.
    public static func continuation(of line: String) -> String? {
        guard let m = line.range(of: #"^\s*([-*+]( \[[ xX]\])?|\d+[.)]) "#, options: .regularExpression) else { return nil }
        if line[m.upperBound...].allSatisfy(\.isWhitespace) { return "" }
        let marker = String(line[m])
        if let d = marker.range(of: #"\d+"#, options: .regularExpression), let n = Int(marker[d]) {
            return marker.replacingCharacters(in: d, with: String(n + 1))
        }
        return marker.replacingOccurrences(of: #"\[[xX]\]"#, with: "[ ]", options: .regularExpression)
    }
}

/// Goes over the lines once. Each `read` method handles the lines of one block and stops at the line after it.
private struct BlockParser {
    private let lines: [String]
    private var next = 0
    private var blocks: [Block] = []
    private var paragraph: [String] = []

    init(_ source: String) { lines = source.components(separatedBy: "\n") }

    mutating func parse() -> [Block] {
        while next < lines.count {
            let text = trimmed(next)
            if isFence(text) {
                readCode()
            } else if text.hasPrefix("|") {
                readTable()
            } else {
                readLine(text)
            }
        }
        endParagraph()
        return blocks
    }

    private func trimmed(_ line: Int) -> String { lines[line].trimmingCharacters(in: .whitespaces) }
    private func isFence(_ text: String) -> Bool { text.hasPrefix("```") }

    private mutating func add(_ block: Block) {
        endParagraph()
        blocks.append(block)
    }

    private mutating func endParagraph() {
        if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
        paragraph = []
    }

    private mutating func readLine(_ text: String) {
        if text.isEmpty {
            endParagraph()
        } else if let block = singleLineBlock(text) {
            add(block)
        } else {
            paragraph.append(text)
        }
        next += 1
    }

    /// A block that takes exactly one line, or nil when the line is part of a paragraph.
    private func singleLineBlock(_ text: String) -> Block? {
        if let heading = heading(text) { return heading }
        if ["---", "***", "___"].contains(text) { return .rule }
        if let item = listItem(text) { return item }
        if text.hasPrefix(">") { return .quote(text.dropFirst().trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private func heading(_ text: String) -> Block? {
        let level = text.prefix { $0 == "#" }.count
        guard (1...6).contains(level), text.dropFirst(level).first == " " else { return nil }
        return .heading(level, text.dropFirst(level).trimmingCharacters(in: .whitespaces))
    }

    private func listItem(_ text: String) -> Block? {
        let line = lines[next]
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
        if let box = Markdown.checkbox(line) {
            return .check(indent: indent, done: box.done, text: box.text, line: next)
        }
        if ["- ", "* ", "+ "].contains(where: text.hasPrefix) || text == "-" {
            return .bullet(indent: indent, marker: "•", text: text.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        if let number = text.range(of: #"^\d+[.)] "#, options: .regularExpression) {
            return .bullet(indent: indent, marker: text[number].trimmingCharacters(in: .whitespaces), text: String(text[number.upperBound...]))
        }
        return nil
    }

    private mutating func readCode() {
        var code: [String] = []
        let language = trimmed(next).drop { $0 == "`" }.trimmingCharacters(in: .whitespaces).lowercased()
        next += 1
        while next < lines.count, !isFence(trimmed(next)) {
            code.append(lines[next])
            next += 1
        }
        next += 1
        let text = code.joined(separator: "\n")
        add(language == "mermaid" ? .diagram(text) : .code(text))
    }

    private mutating func readTable() {
        var rows: [[String]] = []
        while next < lines.count, trimmed(next).hasPrefix("|") {
            let row = trimmed(next)
            let isSeparator = row.allSatisfy { "|-: ".contains($0) }
            if !isSeparator { rows.append(cells(row)) }
            next += 1
        }
        endParagraph()
        if !rows.isEmpty { add(.table(rows)) }
    }

    private func cells(_ row: String) -> [String] {
        var inner = row.dropFirst()
        if inner.last == "|" { inner = inner.dropLast() }
        return inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
