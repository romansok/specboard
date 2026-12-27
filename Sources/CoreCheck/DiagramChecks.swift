import AppKit
import Core
@testable import Interface
import PDFKit

@MainActor
func checkDiagrams() {
    check(Markdown.parse("```mermaid\npie\n```\n``` Mermaid \na\n\nb\n```\n```mermaidx\nc\n```\n```mermaid") == [.diagram("pie"), .diagram("a\n\nb"), .code("c"), .diagram("")], "code blocks named mermaid are diagrams")

    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let renderer = DiagramRenderer(script: repository.appendingPathComponent("Resources/mermaid/mermaid.min.js"))
    /// Asks for all of them at once.
    func draw(_ sources: [String], dark: Bool = true, with renderer: DiagramRenderer) -> [Result<NSImage, Error>] {
        var results: [Int: Result<NSImage, Error>] = [:]
        for (number, source) in sources.enumerated() {
            Task { do { results[number] = .success(try await renderer.draw(source, dark: dark)) } catch { results[number] = .failure(error) } }
        }
        wait(30, until: { results.count == sources.count })
        return sources.indices.map { results[$0] ?? .failure(DiagramRenderer.Failure(errorDescription: "It took too long.")) }
    }
    func problem(_ result: Result<NSImage, Error>) -> String? { if case .failure(let error) = result { error.localizedDescription } else { nil } }

    let kinds = ["flowchart LR\nA-->B", "sequenceDiagram\nA->>B: hi", "stateDiagram-v2\n[*] --> A", "classDiagram\nA --> B", "erDiagram\nA ||--o{ B : has",
                 "gantt\ndateFormat YYYY-MM-DD\nsection S\nA :2027-01-01, 3d", "pie\n\"a\" : 1\n\"b\" : 2", "mindmap\n  root\n    a", "gitGraph\ncommit"]
    let bad = "flowchart LR\nA[open --> B"
    let results = draw(kinds + [bad, "nothing", ""], with: renderer)
    check(results.prefix(kinds.count).allSatisfy { problem($0) == nil }, "every kind of diagram is drawn: \(results.prefix(kinds.count).compactMap(problem))")
    check(results.suffix(3).allSatisfy { problem($0).map { !$0.isEmpty && !$0.contains("\n") } ?? false } && problem(results[kinds.count])?.contains("line 2") == true, "a diagram with a mistake says what is wrong in one line")
    let long = "flowchart TD\n" + (0..<200).map { "N\($0) --> N\($0 + 1)" }.joined(separator: "\n")
    check(problem(draw([long], with: renderer)[0]) == "It is empty or too large.", "a diagram that is too large isn't shown cut off")
    check(renderer.existing(kinds[0], dark: true) != nil && renderer.existing(kinds[0], dark: false) == nil && renderer.existing(bad, dark: true) == nil, "a diagram is drawn once for each appearance")
    check(problem(draw([kinds[0]], with: DiagramRenderer(script: nil))[0]) != nil, "without Mermaid the reason is shown")

    // Which words are on each half of each line, as they appear in the picture.
    let hebrew = "flowchart TD\nA[\"אבג API דהו<br/>זחט יכל<br/>one two\"]"
    guard case .success(let picture) = draw([hebrew], with: renderer)[0], let data = (picture.representations.first as? NSPDFImageRep)?.pdfRepresentation, let page = PDFDocument(data: data)?.page(at: 0) else {
        return check(false, "a diagram in Hebrew is drawn")
    }
    let lines = (page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? []).map { $0.bounds(for: page) }.sorted { $0.midY > $1.midY }
    func words(_ area: CGRect) -> String { (page.selection(for: area)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    let halves = lines.map { line in line.divided(atDistance: line.width / 2, from: .minXEdge) }.map { [words($0.slice), words($0.remainder)] }
    check(halves.count == 3 && zip(lines, lines.dropFirst()).allSatisfy { $0.midY > $1.midY + 8 }, "lines of a label in Hebrew stay apart")
    check(halves.count == 3 && halves[0][0].contains("דהו") && halves[0][1].contains("אבג") && halves[1] == ["יכל", "זחט"] && halves[2] == ["one", "two"], "every line of a label is in order and reads from its own side: \(halves)")
}
