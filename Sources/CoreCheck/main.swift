// Checks the storage and Markdown code against a throwaway database. Run: swift run CoreCheck
import Core
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "  ok   \(name)" : "  FAIL \(name)")
    if !ok { failures += 1 }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("specboard-check-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: dir) }

try MainActor.assumeIsolated {
    var store: Store! = try Store(directory: dir)
    let p = store.addProject(name: "My AI Project", key: "AI")!
    let spec = store.addSpec(projectID: p.id, title: "מפרט סוכן")!
    let a = store.addItem(projectID: p.id, title: "a", specID: spec.id)!
    let b = store.addItem(projectID: p.id, title: "b")!
    let c = store.addItem(projectID: p.id, title: "c")!
    check(store.key(for: c) == "AI-3", "keys count up")
    store.move(c.id, to: .todo, before: a.id)
    check(store.column(.todo, in: p.id).map(\.title) == ["c", "a", "b"], "reorder in a column")
    store.move(a.id, to: .done)
    store.move(b.id, to: .done, before: a.id)
    var edited = store.item(a.id)!
    edited.body = "שלום \"quotes\" '; DROP TABLE items; -- 🚀"
    edited.labels = "rag, , eval"
    store.update(edited)
    store.deleteItem(c.id)
    check(store.addItem(projectID: p.id, title: "d")!.number == 4, "deleted numbers are not reused")

    store = nil
    store = try Store(directory: dir)
    check(store.column(.done, in: p.id).map(\.title) == ["b", "a"], "status and order survive a restart")
    check(store.item(a.id)?.body == edited.body, "Hebrew, quotes and emoji survive a restart")
    check(store.item(a.id)?.labelList == ["rag", "eval"], "labels")
    check(store.item(a.id)?.specID == spec.id, "spec link survives a restart")

    let copy = dir.appendingPathComponent("copy")
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    try store.backup(to: copy.appendingPathComponent("specboard.sqlite"))
    try store.backup(to: copy.appendingPathComponent("specboard.sqlite"))
    check(try Store(directory: copy).items.count == store.items.count, "backup opens as a full copy")

    store.deleteSpec(spec.id)
    check(store.item(a.id) != nil && store.item(a.id)?.specID == nil, "deleting a spec keeps its tasks")
    check(store.addProject(name: "dup", key: "AI") == nil && store.errorMessage != nil, "duplicate key is reported")
    store.deleteProject(p.id)
    check(store.items.isEmpty && store.projects.isEmpty, "deleting a project deletes its content")
}

let md = "# T\npara\nmore\n- x\n  - [ ] todo\n- [x] did\n1. one\n```\n# code\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n> q"
check(Markdown.parse(md) == [
    .heading(1, "T"), .paragraph("para\nmore"), .bullet(indent: 0, marker: "•", text: "x"),
    .check(indent: 1, done: false, text: "todo", line: 4), .check(indent: 0, done: true, text: "did", line: 5),
    .bullet(indent: 0, marker: "1.", text: "one"), .code("# code"), .table([["a", "b"], ["1", "2"]]), .quote("q"),
], "markdown blocks")
check(Markdown.toggle(md, line: 4).contains("  - [x] todo"), "toggle checkbox")
check(Markdown.isRTL("**שלום** x") == true && Markdown.isRTL("API של הסוכן") == true
    && Markdown.isRTL("- [x] לבדוק latency") == true && Markdown.isRTL("`run()` מפעיל") == true
    && Markdown.isRTL("2. Deploy לסביבת staging") == true
    && Markdown.isRTL("Use the word שלום here") == false && Markdown.isRTL("- 12") == nil, "line direction")
check(Markdown.directions("שלום\n- \n```\nשלום\n```\n\nhello") == [true, true, false, false, false, true, false], "directions in a document")
check(Markdown.continuation(of: "  - [x] א") == "  - [ ] " && Markdown.continuation(of: "9. a") == "10. "
    && Markdown.continuation(of: "- ") == "" && Markdown.continuation(of: "a") == nil, "list continuation")

print(failures == 0 ? "All checks passed" : "\(failures) failed")
if failures > 0 { exit(1) }
