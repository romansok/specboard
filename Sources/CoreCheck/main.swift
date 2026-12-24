// Checks the storage and Markdown code against a throwaway database. Run: swift run CoreCheck
import API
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

// The log: size limit, one line per entry, and nothing the user wrote.
try MainActor.assumeIsolated {
    let folder = dir.appendingPathComponent("log"), limit = 20_000
    let log = Log(directory: folder, maxFileSize: limit)
    let current = log.file!, previous = current.deletingLastPathComponent().appendingPathComponent("specboard.previous.log")
    func text(_ url: URL) -> String { log.flush(); return (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    let store = try Store(directory: folder, log: log)
    let p = try store.addProject(name: "secret-name", key: "LOG")
    var task = try store.addItem(projectID: p.id, title: "secret-title")
    for n in 1...50 { task.body = "secret-body \(n)"; try store.update(task) }
    try store.move(task.id, to: .done)
    _ = refusal { try store.atomically { try store.deleteItem("x") } }
    log.error("The export failed", CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/secret-title.md"]))
    log.info("two\nlines")
    let lines = text(current).split(separator: "\n")
    check(["Project LOG created", "Task LOG-1 created", "Task LOG-1 moved to done", "two lines"].allSatisfy { part in lines.contains { $0.hasSuffix(" INFO  \(part)") } }
        && lines.contains { $0.contains(" ERROR ") && $0.contains("undone") } && !text(current).contains("secret"), "the log has actions and errors, without the user's text")
    check(lines.filter { $0.contains("LOG-1 edited: description") }.count == 1, "typing is logged once, not on every key")

    try FileManager.default.removeItem(at: current)
    var largest = 0
    for n in 1...1000 {
        log.info("entry \(n) \(String(repeating: "x", count: 80))")
        if n % 20 == 0 { largest = max(largest, text(current).utf8.count, text(previous).utf8.count) }
    }
    let kept = (text(previous) + text(current)).split(separator: "\n").compactMap { $0.split(separator: " ").dropFirst(3).first.flatMap { Int($0) } }
    check(largest > limit / 2 && largest <= limit && kept.last == 1000 && kept == Array((kept.first ?? 0)...1000) && kept.count > 100, "a full log replaces the oldest entries and keeps the newest")
    let mode = try FileManager.default.attributesOfItem(atPath: current.path)[.posixPermissions] as? Int
    check(mode == 0o600, "only this user can read the log")
}

// The API: rules through the router, then real connections.
try MainActor.assumeIsolated {
    let folder = dir.appendingPathComponent("api")
    let store = try Store(directory: folder)
    let router = Router(store: store)
    func call(_ method: String, _ path: String, _ body: Any? = nil, headers: [String: String] = ["host": "127.0.0.1:4747"]) -> (status: Int, json: Any?) {
        let parts = URLComponents(string: "/v1/" + path)!
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let request = Request(method: method, path: parts.path.split(separator: "/").map(String.init), query: query,
            headers: headers, body: body.map { try! JSONSerialization.data(withJSONObject: $0) } ?? Data())
        let response = MainActor.assumeIsolated { router.respond(to: request) }
        return (response.status, response.json)
    }
    func object(_ result: (status: Int, json: Any?)) -> [String: Any] { result.json as? [String: Any] ?? [:] }
    func list(_ result: (status: Int, json: Any?)) -> [[String: Any]] { result.json as? [[String: Any]] ?? [] }
    func titles(_ path: String) -> [String] { list(call("GET", path)).map { $0["title"] as! String } }

    let local = "127.0.0.1:4747"
    let fromPages: [[String: String]] = [
        ["host": local, "origin": "https://example.com"], ["host": local, "origin": "null"], ["host": local, "sec-fetch-site": "cross-site"],
        ["host": local, "sec-fetch-site": "same-site"], ["host": "example.com:4747"], ["host": "127.0.0.1.example.com"], ["host": ""], [:],
    ]
    check(fromPages.allSatisfy { call("POST", "projects", ["name": "x"], headers: $0).status == 403 } && store.projects.isEmpty, "API refuses web pages")
    check(["localhost:4747", "LOCALHOST", local].allSatisfy { call("GET", "projects", headers: ["host": $0, "sec-fetch-site": "none"]).status == 200 }, "API accepts local programs")
    let web = call("POST", "projects", ["name": "Web"])
    check(web.status == 201 && object(web)["key"] as? String == "WEB" && call("POST", "projects", ["name": "x", "key": "WEB"]).status == 409, "API creates projects")
    check(object(call("PATCH", "projects/web", ["name": "אתר"]))["name"] as? String == "אתר" && store.projects[0].name == "אתר", "API renames by key")

    let spec = object(call("POST", "projects/WEB/specs", ["title": "כניסה", "body": "א\n🚀", "status": "ready"]))
    let specID = spec["id"] as! String
    check(object(call("GET", "specs/\(specID)"))["body"] as? String == "א\n🚀" && list(call("GET", "projects/WEB/specs?search=כניסה&status=ready")).first?["body"] == nil, "API reads specs; lists leave out the text")

    let made = call("POST", "projects/WEB/tasks", ["title": "a", "description": "d", "priority": "urgent", "type": "bug", "labels": ["x", "y"], "specId": specID])
    let a = object(made)
    check(made.status == 201 && a["key"] as? String == "WEB-1" && a["status"] as? String == "todo" && a["priority"] as? String == "urgent"
        && a["labels"] as? [String] == ["x", "y"] && a["specId"] as? String == specID, "API creates a full task")
    for title in ["b", "c"] { _ = call("POST", "projects/WEB/tasks", ["title": title]) }
    _ = call("PATCH", "tasks/WEB-3", ["before": "WEB-1"])
    check(titles("projects/WEB/tasks?status=todo") == ["c", "a", "b"], "API reorders")
    _ = call("PATCH", "tasks/WEB-1", ["status": "todo"])
    check(titles("projects/WEB/tasks") == ["c", "a", "b"], "setting the same status keeps the place")
    let edited = object(call("PATCH", "tasks/WEB-1", ["status": "done", "title": "a2", "specId": NSNull()] as [String: Any]))
    check(edited["status"] as? String == "done" && edited["title"] as? String == "a2" && edited["specId"] is NSNull && edited["description"] as? String == "d", "API edits only what was sent")
    check(titles("projects/WEB/tasks?status=done&search=A2") == ["a2"] && titles("projects/WEB/tasks?specId=\(specID)").isEmpty, "API filters")

    func byNumber(_ items: [Item]) -> [Item] { items.sorted { $0.number < $1.number } }
    let before = (byNumber(store.items), store.specs, store.projects)
    let bad: [(String, String, Any?)] = [
        ("POST", "projects", ["name": " "]), ("POST", "projects", ["name": "x", "key": "a-b"]), ("POST", "projects", ["name": 5]), ("POST", "projects", [1]), ("POST", "projects", nil),
        ("PATCH", "projects/WEB", ["key": "NEW"]), ("POST", "projects/WEB/tasks", [String: String]()), ("POST", "projects/WEB/tasks", ["title": "a\nb"]),
        ("PATCH", "tasks/WEB-1", ["status": "Done"]), ("PATCH", "tasks/WEB-1", ["titel": "x"]), ("PATCH", "tasks/WEB-1", ["title": NSNull()]), ("PATCH", "tasks/WEB-1", ["labels": ["a,b"]]),
        ("PATCH", "tasks/WEB-1", ["title": "changed", "before": "WEB-2"]), ("PATCH", "specs/\(specID)", ["title": ""]), ("GET", "projects/WEB/tasks?state=todo", nil), ("GET", "projects/WEB/tasks?status=x", nil),
    ]
    check(bad.allSatisfy { call($0.0, $0.1, $0.2).status == 400 }, "API refuses bad input")
    check(["projects/NO", "tasks/WEB-9", "specs/x", "nothing", "projects/WEB/x", "tasks"].allSatisfy { call("GET", $0).status == 404 }
        && call("PATCH", "tasks/WEB-1", ["specId": "x"]).status == 404 && call("PUT", "tasks/WEB-1").status == 405, "API reports unknown addresses and records")
    check(before == (byNumber(store.items), store.specs, store.projects), "refused requests change nothing")

    let stamp = object(call("GET", "specs/\(specID)"))["updatedAt"] as! String
    let first = call("PATCH", "specs/\(specID)", ["body": "1", "ifUpdatedAt": stamp]), late = call("PATCH", "specs/\(specID)", ["body": "2", "ifUpdatedAt": stamp])
    check(first.status == 200 && late.status == 409 && store.spec(specID)?.body == "1", "an edit based on an old version is refused")
    let again = try Store(directory: folder)
    check(object((200, Router(store: again).respond(to: Request(method: "GET", path: ["v1", "specs", specID], query: [:], headers: ["host": local], body: Data())).json))["updatedAt"] as? String
        == object(first)["updatedAt"] as? String, "times read the same after a restart")
    let kept = store.items
    check(refusal { try store.atomically { try store.deleteItem(kept[0].id); try store.addSpec(projectID: "x") } } == .notFound("project")
        && store.items.map(\.id).sorted() == kept.map(\.id).sorted(), "a failed group of changes is undone")

    // Real connections
    let server = Server(store: store), rival = Server(store: try Store(directory: dir.appendingPathComponent("rival")))
    @MainActor func address(_ server: Server) -> URL? {
        let limit = Date().addingTimeInterval(5)
        while Date() < limit { if case .running(let url) = server.state { return url }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return nil
    }
    func fetch(_ url: URL, _ method: String = "GET", _ body: Data? = nil, origin: String? = nil) -> (Int, Data)? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        (request.httpMethod, request.httpBody) = (method, body)
        request.setValue(origin, forHTTPHeaderField: "Origin")
        final class Box: @unchecked Sendable { var value: (Int, Data)?; var done = false }
        let box = Box()
        URLSession.shared.dataTask(with: request) { data, response, _ in
            DispatchQueue.main.async { box.value = (response as? HTTPURLResponse).map { ($0.statusCode, data ?? Data()) }; box.done = true }
        }.resume()
        while !box.done { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        return box.value
    }
    server.start(port: 0)
    guard let url = address(server) else { check(false, "server starts"); return }
    rival.start(port: UInt16(url.port!))
    let other = address(rival)
    check(other != nil && other?.port != url.port, "a taken port is replaced by a free one")
    let connection = try JSONSerialization.jsonObject(with: Data(contentsOf: server.connectionFile)) as? [String: String]
    check(connection == ["url": url.absoluteString], "the connection file has the address")
    check(fetch(url.appendingPathComponent("projects"))?.0 == 200 && fetch(url.appendingPathComponent("projects"), origin: "https://example.com")?.0 == 403, "server refuses web pages")
    let long = String(repeating: "שלום 🚀\n", count: 200_000)
    let sent = try JSONSerialization.data(withJSONObject: ["body": long])
    let saved = fetch(url.appendingPathComponent("specs/\(specID)"), "PATCH", sent)
    check(saved?.0 == 200 && store.spec(specID)?.body == long, "a \(sent.count / 1_000_000) MB spec arrives whole")
    check(fetch(url.appendingPathComponent("specs/\(specID)"), "PATCH", Data(count: 10_500_000)).map { $0.0 == 413 } ?? true
        && store.spec(specID)?.body == long, "an oversized body is refused")
    check((1...100).allSatisfy { fetch(url.appendingPathComponent("projects/WEB/tasks"), "POST", Data("{\"title\":\"t\($0)\"}".utf8))?.0 == 201 }
        && Set(store.items.map(\.number)).count == store.items.count, "100 requests in a row")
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
