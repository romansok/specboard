// Checks the storage and Markdown code against a throwaway database. Run: swift run CoreCheck
import Core
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "  ok   \(name)" : "  FAIL \(name)")
    if !ok { failures += 1 }
}
/// The error a refused change throws, or nil when it was accepted.
func refusal<T>(_ work: () throws -> T) -> StoreError? {
    do { _ = try work(); return nil } catch { return error as? StoreError }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("specboard-check-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: dir) }

try MainActor.assumeIsolated {
    var store: Store! = try Store(directory: dir)
    let p = try store.addProject(name: "My AI Project", key: "AI")
    let spec = try store.addSpec(projectID: p.id, title: "מפרט סוכן")
    let a = try store.addItem(projectID: p.id, title: "a", specID: spec.id)
    let b = try store.addItem(projectID: p.id, title: "b")
    let c = try store.addItem(projectID: p.id, title: "c")
    check(store.key(for: c) == "AI-3", "keys count up")
    try store.move(c.id, to: .todo, before: a.id)
    check(store.column(.todo, in: p.id).map(\.title) == ["c", "a", "b"], "reorder in a column")
    try store.move(a.id, to: .done)
    try store.move(b.id, to: .done, before: a.id)
    var edited = store.item(a.id)!
    edited.body = "שלום \"quotes\" '; DROP TABLE items; -- 🚀"
    edited.labels = "rag, , eval"
    try store.update(edited)
    try store.deleteItem(c.id)
    check(try store.addItem(projectID: p.id, title: "d").number == 4, "deleted numbers are not reused")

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

    try store.deleteSpec(spec.id)
    check(store.item(a.id) != nil && store.item(a.id)?.specID == nil, "deleting a spec keeps its tasks")
    check(refusal { try store.addProject(name: "dup", key: "AI") } == .conflict("The key AI is already in use."), "duplicate key is reported")
    try store.deleteProject(p.id)
    check(store.items.isEmpty && store.projects.isEmpty, "deleting a project deletes its content")
}

// Import: a folder with subfolders, odd encodings, and files that must be left out.
try MainActor.assumeIsolated {
    let root = dir.appendingPathComponent("docs"), fm = FileManager.default
    func put(_ path: String, _ data: Data) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    try put("מפרט 2.md", Data("# מפרט 2\n\nתוכן".utf8))
    try put("מפרט 10.md", Data("# כותרת אחרת\nתוכן".utf8))
    try put("sub/deep/Notes.MD", Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb".utf8))
    try put("sub/windows.md", Data([0xF9, 0xEC, 0xE5, 0xED]))
    try put("binary.md", Data([1, 0, 2]))
    try put("big.md", Data(count: 2_000_001))
    for skipped in ["a.txt", ".hidden.md", ".git/x.md", "node_modules/p/README.md"] { try put(skipped, Data("no".utf8)) }

    let files = SpecImport.scan([root, root.appendingPathComponent("מפרט 2.md")]).files
    func file(_ title: String) -> SpecImport.File? { files.first { $0.title == title } }
    check(files.map(\.title) == ["big", "binary", "Notes", "windows", "מפרט 2", "מפרט 10"], "finds .md in subfolders once each, sorted")
    check(file("מפרט 2")?.body == "תוכן" && file("מפרט 10")?.body == "# כותרת אחרת\nתוכן", "drops only a heading that repeats the file name")
    check(file("Notes")?.body == "a\nb" && file("windows")?.body == "שלום", "line endings and old Hebrew encoding")
    check(file("Notes")?.location == "docs/sub/deep", "shows the folder")
    check(file("binary")?.body == nil && file("big")?.body == nil && file("big")?.problem != nil, "unreadable files are reported")

    var store: Store! = try Store(directory: dir.appendingPathComponent("import"))
    let p = try store.addProject(name: "p", key: "P")
    check(try store.importSpecs(files, into: p.id).count == 4, "imports readable files")
    let titles = store.specs.map(\.title)
    store = nil
    store = try Store(directory: dir.appendingPathComponent("import"))
    check(titles == ["Notes", "windows", "מפרט 2", "מפרט 10"] && store.specs.map(\.title) == titles, "imported specs and order survive a restart")
    check(refusal { try store.importSpecs(files, into: "missing") } == .notFound("project") && store.specs.count == 4, "a failed import adds nothing")
}

// Rules every caller gets, whether the app or anything else that uses the store.
try MainActor.assumeIsolated {
    let folder = dir.appendingPathComponent("rules")
    let store = try Store(directory: folder)
    let web = try store.addProject(name: "  Web site ", key: "WEB"), other = try store.addProject(name: "Other", key: "OTH")
    let spec = try store.addSpec(projectID: web.id, title: "Login", body: "כניסה"), foreign = try store.addSpec(projectID: other.id)
    let task = try store.addItem(projectID: web.id, title: " Fix login ", specID: spec.id)
    check(web.name == "Web site" && task.title == "Fix login", "names are trimmed")

    func isInvalid(_ error: StoreError?) -> Bool { if case .invalid = error { true } else { false } }
    check(isInvalid(refusal { try store.addProject(name: " ", key: "X") }) && isInvalid(refusal { try store.renameProject(web.id, to: "") })
        && isInvalid(refusal { try store.addItem(projectID: web.id, title: "\n") }) && isInvalid(refusal { try store.addSpec(projectID: web.id, title: " ") }),
        "empty names are refused")
    check(["", "web", "A-B", "TOOLONG", "עבר"].allSatisfy { key in isInvalid(refusal { try store.addProject(name: "x", key: key) }) }, "bad keys are refused")
    var linked = task
    linked.specID = foreign.id
    check(isInvalid(refusal { try store.update(linked) }) && isInvalid(refusal { try store.addItem(projectID: web.id, title: "x", specID: foreign.id) }),
        "a task can't link to another project's spec")
    try store.deleteSpec(foreign.id)
    check(refusal { try store.move("x", to: .done) } == .notFound("task") && refusal { try store.deleteItem("x") } == .notFound("task")
        && refusal { try store.update(foreign) } == .notFound("spec") && refusal { try store.deleteSpec("x") } == .notFound("spec")
        && refusal { try store.deleteProject("x") } == .notFound("project") && refusal { try store.addSpec(projectID: "x") } == .notFound("project"),
        "missing records are reported")
    check(store.projects.count == 2 && store.items.map(\.title) == ["Fix login"] && store.items[0].specID == spec.id && store.specs.map(\.id) == [spec.id], "refused changes leave nothing behind")

    var sneaky = task
    (sneaky.status, sneaky.position, sneaky.labels) = (.done, 9, "auth")
    try store.update(sneaky)
    let saved = try Store(directory: folder).item(task.id)
    check(saved?.status == .todo && saved?.position == 0 && saved?.labels == "auth" && store.item(task.id)?.status == .todo, "an edit can't change status")

    check(store.suggestedKey(for: "Web") == "WEB2" && store.suggestedKey(for: "אתר") == "PRJ" && store.suggestedKey(for: "Big New Idea") == "BNI", "suggested keys")
    check(["web-1", "LOGIN", "auth", " "].allSatisfy { store.column(.todo, in: web.id, matching: $0).count == 1 }
        && store.column(.todo, in: web.id, matching: "zzz").isEmpty, "task search")
    check(store.specs(in: web.id, matching: "כניסה").map(\.id) == [spec.id] && store.specs(in: other.id).isEmpty, "spec search")
    check(store.items(linkedTo: spec.id).map(\.id) == [task.id] && spec.markdown == "# Login\n\nכניסה\n", "linked tasks and Markdown export")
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
