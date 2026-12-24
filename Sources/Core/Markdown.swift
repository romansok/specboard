import Foundation

/// The subset of Markdown that specs need, split into blocks for display.
public enum Block: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet(indent: Int, marker: String, text: String)
    case check(indent: Int, done: Bool, text: String, line: Int)
    case code(String)
    case quote(String)
    case table([[String]])
    case rule
}

public enum Markdown {
    public static func parse(_ source: String) -> [Block] {
        let lines = source.components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var i = 0
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        while i < lines.count {
            let line = lines[i]
            let text = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
            let hashes = text.prefix { $0 == "#" }.count
            if text.hasPrefix("```") {
                flush()
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                blocks.append(.code(code.joined(separator: "\n")))
            } else if text.isEmpty {
                flush()
            } else if (1...6).contains(hashes), text.dropFirst(hashes).first == " " {
                flush()
                blocks.append(.heading(hashes, text.dropFirst(hashes).trimmingCharacters(in: .whitespaces)))
            } else if ["---", "***", "___"].contains(text) {
                flush(); blocks.append(.rule)
            } else if let box = checkbox(line) {
                flush()
                blocks.append(.check(indent: indent, done: box.done, text: box.text, line: i))
            } else if ["- ", "* ", "+ "].contains(where: { text.hasPrefix($0) }) || text == "-" {
                flush()
                blocks.append(.bullet(indent: indent, marker: "•", text: text.dropFirst().trimmingCharacters(in: .whitespaces)))
            } else if let m = text.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                flush()
                blocks.append(.bullet(indent: indent, marker: text[m].trimmingCharacters(in: .whitespaces), text: String(text[m.upperBound...])))
            } else if text.hasPrefix(">") {
                flush()
                blocks.append(.quote(text.dropFirst().trimmingCharacters(in: .whitespaces)))
            } else if text.hasPrefix("|") {
                flush()
                var rows: [[String]] = []
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard row.hasPrefix("|") else { break }
                    if !row.allSatisfy({ "|-: ".contains($0) }) {
                        var inner = row.dropFirst()
                        if inner.last == "|" { inner = inner.dropLast() }
                        rows.append(inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                    }
                    i += 1
                }
                if !rows.isEmpty { blocks.append(.table(rows)) }
                continue
            } else {
                paragraph.append(text)
            }
            i += 1
        }
        flush()
        return blocks
    }

    private static func checkbox(_ line: String) -> (done: Bool, text: String)? {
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
    /// English term wrong ("API של הסוכן"). Here a line is also RTL when at least a third of its words are.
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

    /// Direction of every source line. Code is LTR; lines without letters follow the line above.
    public static func directions(_ source: String) -> [Bool] {
        var previous = true, inCode = false
        return source.components(separatedBy: "\n").map { line in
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
