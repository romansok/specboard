@testable import API
@testable import Core
import Foundation
import Network

/// Requests given straight to the router.
@MainActor
func checkRequests(in dir: URL) throws {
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
    let listed = call("GET", "projects/WEB/tasks?search=d").json as? [[String: Any]]
    check(listed?.count == 1 && listed?.first?["title"] as? String == "a" && listed?.first?["description"] == nil && object(call("GET", "tasks/WEB-1"))["description"] as? String == "d", "the list of tasks leaves out the descriptions, but finds text in them")
    // Editing parts of a text
    let text = "## מטרה\n- [ ] one 🚀\n- [ ] two\n- [ ] two more"
    _ = call("PATCH", "specs/\(specID)", ["body": text])
    func edit(_ edits: Any, _ more: [String: Any] = [:]) -> Int { call("PATCH", "specs/\(specID)", more.merging(["edits": edits]) { $1 }).status }
    func body() -> String? { object(call("GET", "specs/\(specID)"))["body"] as? String }
    check(edit([["find": "- [ ] one 🚀", "replace": "- [x] one 🚀"], ["find": "[x] one", "replace": "[x] first"], ["find": "- [ ] two\n", "replace": ""]]) == 200 && body() == "## מטרה\n- [x] first 🚀\n- [ ] two more", "API edits parts of a text, in order")
    let unedited = body(), one = ["find": "first", "replace": "1"]
    check(edit([one, ["find": "gone", "replace": ""]]) == 409 && edit([one, ["find": "- [", "replace": ""]]) == 400 && edit([["find": "", "replace": "x"]]) == 400 && edit([one], ["body": "x"]) == 400 && edit([["find": "first"]]) == 400
        && edit("x") == 400 && edit([["find": "first", "replace": 1]]) == 400 && edit([one], ["ifUpdatedAt": "old"]) == 409 && edit([["find": "FIRST", "replace": ""]]) == 409 && body() == unedited, "API refuses edits that aren't clear, and then saves none")
    check((try? "aaa".applying([TextEdit(find: "aa", replace: "b")])) == nil && (try? "a".applying([])) == "a" && (try? "ab".applying([TextEdit(find: "b", replace: "$1\\")])) == "a$1\\", "edits count overlapping matches and keep signs as they are")
    _ = call("PATCH", "tasks/WEB-2", ["description": "do this"])
    check(object(call("PATCH", "tasks/WEB-2", ["edits": [["find": "this", "replace": "that"]], "priority": "low"]))["description"] as? String == "do that", "API edits part of a description")
    _ = call("PATCH", "tasks/WEB-2", ["description": ""])
    let old = String(repeating: "x", count: 300)
    _ = call("PATCH", "tasks/WEB-1", ["description": old]); _ = call("PATCH", "tasks/WEB-1", ["description": "d"])
    func log(_ query: String) -> [String] { list(call("GET", "tasks/WEB-1/changes\(query)")).filter { $0["field"] as? String == "description" }.compactMap { $0["to"] as? String } }
    _ = call("PATCH", "tasks/WEB-1", ["description": old])
    check(log("") == log("?text=full") && log("").contains(old) && log("?text=short").contains(old.prefix(200) + "…") && call("GET", "tasks/WEB-1/changes?text=x").status == 400, "API returns the whole log, or a short one")
    _ = call("PATCH", "tasks/WEB-1", ["description": "d"])
    let edited = object(call("PATCH", "tasks/WEB-1", ["status": "done", "title": "a2", "specId": NSNull()] as [String: Any]))
    check(edited["status"] as? String == "done" && edited["title"] as? String == "a2" && edited["specId"] is NSNull && edited["description"] as? String == "d", "API edits only what was sent")
    let another = try store.addSpec(projectID: store.projects[0].id, title: "another").id
    let both = object(call("PATCH", "tasks/WEB-1", ["specIds": [specID, another]]))
    check(both["specIds"] as? [String] == [specID, another] && both["specId"] as? String == specID && titles("projects/WEB/tasks?specId=\(another)") == ["a2"]
        && call("PATCH", "tasks/WEB-1", ["specIds": [another], "specId": another]).status == 400 && call("PATCH", "tasks/WEB-1", ["specIds": [another, "x"]]).status == 404 && store.tasks[0].specIDs.count == 2, "API links a task to several specs")
    check(object(call("PATCH", "tasks/WEB-1", ["specId": another]))["specIds"] as? [String] == [another] && object(call("PATCH", "tasks/WEB-1", ["specIds": [String]()]))["specId"] is NSNull, "API still takes a single spec")
    try store.deleteSpec(another)
    check(titles("projects/WEB/tasks?status=done&search=A2") == ["a2"] && titles("projects/WEB/tasks?specId=\(specID)").isEmpty, "API filters")

    check(["low", "medium", "high", "urgent"].allSatisfy { object(call("PATCH", "tasks/WEB-1", ["priority": $0]))["priority"] as? String == $0 }, "priority names are fixed")

    _ = call("PATCH", "tasks/WEB-2", ["status": "wont_do"])
    check(store.column(.wontDo, in: store.projects[0].id).map(\.title) == ["b"] && titles("projects/WEB/tasks?status=wont_do") == ["b"] && titles("projects/WEB/tasks").last == "b"
        && object(call("POST", "projects/WEB/tasks", ["title": "x", "status": "wont_do"]))["status"] as? String == "wont_do" && call("DELETE", "tasks/WEB-4").status == 204, "API supports Won't Do")
    _ = call("PATCH", "tasks/WEB-2", ["status": "todo"])

    func byNumber(_ items: [BoardTask]) -> [BoardTask] { items.sorted { $0.number < $1.number } }
    let before = (byNumber(store.tasks), store.specs, store.projects)
    let bad: [(String, String, Any?)] = [
        ("POST", "projects", ["name": " "]), ("POST", "projects", ["name": "x", "key": "a-b"]), ("POST", "projects", ["name": 5]), ("POST", "projects", [1]), ("POST", "projects", nil),
        ("PATCH", "projects/WEB", ["key": "NEW"]), ("POST", "projects/WEB/tasks", [String: String]()), ("POST", "projects/WEB/tasks", ["title": "a\nb"]),
        ("PATCH", "tasks/WEB-1", ["status": "Done"]), ("PATCH", "tasks/WEB-1", ["titel": "x"]), ("PATCH", "tasks/WEB-1", ["title": NSNull()]), ("PATCH", "tasks/WEB-1", ["labels": ["a,b"]]),
        ("PATCH", "tasks/WEB-1", ["title": "changed", "before": "WEB-2"]), ("PATCH", "specs/\(specID)", ["title": ""]), ("GET", "projects/WEB/tasks?state=todo", nil), ("GET", "projects/WEB/tasks?status=x", nil),
    ]
    check(bad.allSatisfy { call($0.0, $0.1, $0.2).status == 400 }, "API refuses bad input")
    check(["projects/NO", "tasks/WEB-9", "specs/x", "nothing", "projects/WEB/x", "tasks"].allSatisfy { call("GET", $0).status == 404 }
        && call("PATCH", "tasks/WEB-1", ["specId": "x"]).status == 404 && call("PUT", "tasks/WEB-1").status == 405, "API reports unknown addresses and records")
    check(before == (byNumber(store.tasks), store.specs, store.projects), "refused requests change nothing")

    let stamp = object(call("GET", "specs/\(specID)"))["updatedAt"] as! String
    let first = call("PATCH", "specs/\(specID)", ["body": "1", "ifUpdatedAt": stamp]), late = call("PATCH", "specs/\(specID)", ["body": "2", "ifUpdatedAt": stamp])
    check(first.status == 200 && late.status == 409 && store.spec(specID)?.body == "1", "an edit based on an old version is refused")
    let again = try Store(directory: folder)
    check(object((200, Router(store: again).respond(to: Request(method: "GET", path: ["v1", "specs", specID], query: [:], headers: ["host": local], body: Data())).json))["updatedAt"] as? String
        == object(first)["updatedAt"] as? String, "times read the same after a restart")
    check(object(call("GET", ""))["app"] as? String == "Specboard" && list(call("GET", "projects")).count == 1 && object(call("GET", "projects/WEB"))["key"] as? String == "WEB"
        && object(call("GET", "tasks/WEB-2"))["title"] as? String == "b", "API reads single records")
    let extra = object(call("POST", "projects", ["name": "Extra", "key": "EX"])), extraSpec = object(call("POST", "projects/EX/specs", ["title": "s"]))["id"] as! String
    _ = call("POST", "projects/EX/tasks", ["title": "one", "specId": extraSpec]); _ = call("POST", "projects/EX/tasks", ["title": "two"])
    check(object(call("PATCH", "specs/\(extraSpec)", ["title": "new", "status": "implemented"]))["status"] as? String == "implemented" && store.spec(extraSpec)?.title == "new", "API edits a spec's title and status")
    check(call("DELETE", "specs/\(extraSpec)").status == 204 && store.spec(extraSpec) == nil && object(call("GET", "tasks/EX-1"))["specId"] is NSNull, "API deletes a spec and keeps its tasks")
    check(call("DELETE", "tasks/EX-1").status == 204 && titles("projects/EX/tasks") == ["two"] && call("DELETE", "tasks/EX-1").status == 404, "API deletes a task")
    check(call("DELETE", "projects/EX").status == 204 && store.project(extra["id"] as? String) == nil && call("GET", "tasks/EX-2").status == 404 && store.projects.count == 1, "API deletes a project with its tasks")

    let kept = store.tasks
    check(refusal { try store.atomically { try store.deleteTask(kept[0].id); try store.addSpec(projectID: "x") } } == .notFound("project")
        && store.tasks.map(\.id).sorted() == kept.map(\.id).sorted(), "a failed group of changes is undone")
}

/// Real connections to a running server.
@MainActor
func checkConnections(in dir: URL) throws {
    let store = try Store(directory: dir.appendingPathComponent("connections"))
    let web = try store.addProject(name: "Web", key: "WEB")
    let specID = try store.addSpec(projectID: web.id, title: "Long").id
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
    let connection = try JSONSerialization.jsonObject(with: Data(contentsOf: server.connectionFile.location)) as? [String: String]
    check(connection == ["url": url.absoluteString] && server.connectionFile.read() == url, "the connection file has the address")
    check(fetch(url.appendingPathComponent("projects"))?.0 == 200 && fetch(url.appendingPathComponent("projects"), origin: "https://example.com")?.0 == 403, "server refuses web pages")
    let long = String(repeating: "שלום 🚀\n", count: 200_000)
    let sent = try JSONSerialization.data(withJSONObject: ["body": long])
    let saved = fetch(url.appendingPathComponent("specs/\(specID)"), "PATCH", sent)
    check(saved?.0 == 200 && store.spec(specID)?.body == long, "a \(sent.count / 1_000_000) MB spec arrives whole")
    check(fetch(url.appendingPathComponent("specs/\(specID)"), "PATCH", Data(count: 10_500_000)).map { $0.0 == 413 } ?? true
        && store.spec(specID)?.body == long, "an oversized body is refused")
    check((1...100).allSatisfy { fetch(url.appendingPathComponent("projects/WEB/tasks"), "POST", Data("{\"title\":\"t\($0)\"}".utf8))?.0 == 201 }
        && Set(store.tasks.map(\.number)).count == store.tasks.count, "100 requests in a row")
}

/// The bytes of a request, whole or broken.
@MainActor
func checkRequestParser() {
    func parse(_ text: String) -> RequestParser.Result { RequestParser.parse(Data(text.utf8)) }
    func refused(_ text: String) -> Int? { if case .refused(let response) = parse(text) { response.status } else { nil } }
    if case .complete(let r) = parse("PATCH /v1/projects/a%20b?search=%D7%90+x&flag&s=a=b HTTP/1.1\r\nHost: h\r\nCONTENT-LENGTH: 3\r\n\r\nabcEXTRA") {
        check(r.method == "PATCH" && r.path == ["v1", "projects", "a b"] && r.query == ["search": "א x", "flag": "", "s": "a=b"] && r.headers["host"] == "h" && r.body == Data("abc".utf8), "a request is read in full")
    } else { check(false, "a request is read in full") }
    let long = String(repeating: "x", count: RequestParser.maxHead)
    check(refused("nonsense\r\n\r\n") == 400 && refused("GET v1 HTTP/1.1\r\n\r\n") == 400 && refused("GET / HTTP/1.1\r\nbad\r\n\r\n") == 400 && refused("GET /%zz HTTP/1.1\r\n\r\n") == 400
        && refused("GET /?a=%zz HTTP/1.1\r\n\r\n") == 400 && refused("GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == 400 && refused("GET / HTTP/1.1\r\nContent-Length: x\r\n\r\n") == 400, "broken requests are refused")
    check(refused("GET / HTTP/1.1\r\nA: \(long)") == 431 && refused("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == 411
        && refused("POST / HTTP/1.1\r\nContent-Length: \(RequestParser.maxBody + 1)\r\n\r\n") == 413, "requests over the limits are refused")
    func waits(_ text: String, continue expected: Bool) -> Bool { if case .incomplete(let expects) = parse(text) { expects == expected } else { false } }
    check(waits("GET / HT", continue: false) && waits("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nab", continue: false)
        && waits("POST / HTTP/1.1\r\nContent-Length: 5\r\nExpect: 100-Continue\r\n\r\n", continue: true), "an unfinished request waits for the rest")
    let text = String(decoding: Response(status: 204).encoded(), as: UTF8.self), body = String(decoding: Response(status: 200, json: ["a": "א/"]).encoded(), as: UTF8.self)
    check(text.hasPrefix("HTTP/1.1 204 No Content\r\n") && !text.contains("Content-Length") && body.contains("Content-Length: 11\r\n") && body.hasSuffix("\r\n\r\n{\"a\":\"א/\"}"), "responses are written in full")
}

/// Trouble in the server itself, and requests that arrive in pieces.
@MainActor
func checkServerFailures(in dir: URL) throws {
    let folder = dir.appendingPathComponent("server"), log = Log(directory: folder), store = try Store(directory: folder, log: log)
    let project = try store.addProject(name: "p", key: "P")
    let server = Server(store: store, log: log)
    server.start(port: 0)
    var url: URL?
    guard wait(until: { if case .running(let at) = server.state { url = at }; return url != nil }), let port = url?.port else { return check(false, "server starts") }

    let line = "POST /v1/projects/P/tasks HTTP/1.1\r\nHost: 127.0.0.1\r\n"
    check(exchange(port, [line + "Content-Length: 13\r\nExpect: 100-continue\r\n\r\n", "{\"title\"", ":\"a\"}"]).hasPrefix("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 201 Created\r\n") && store.tasks.map(\.title) == ["a"], "a request in pieces is put together")
    check(exchange(port, ["nonsense\r\n\r\n"]).hasPrefix("HTTP/1.1 400 "), "a broken request gets an answer")
    check(exchange(port, [line + "Content-Length: 99\r\n\r\n{"], closing: true).isEmpty && store.tasks.count == 1, "a request cut in the middle changes nothing")

    try Database(path: store.fileURL.path).run("CREATE TRIGGER no_new BEFORE INSERT ON specs BEGIN SELECT RAISE(ABORT, 'disk trouble'); END")
    let request = Request(method: "POST", path: ["v1", "projects", project.id, "specs"], query: [:], headers: ["host": "localhost"], body: Data(#"{"title":"x"}"#.utf8))
    let failed = Router(store: store).respond(to: request)
    check(failed.status == 500 && failed.summary.contains("disk trouble") && store.specs.isEmpty, "API reports a change that can't be saved")
    _ = exchange(port, ["POST /v1/projects/P/specs HTTP/1.1\r\nHost: localhost\r\nContent-Length: 13\r\n\r\n{\"title\":\"x\"}"])
    log.flush()
    check(try String(contentsOf: log.file!, encoding: .utf8).contains(" ERROR API POST /v1/projects/P/specs: 500"), "a failed save is logged as an error")

    let blocked = dir.appendingPathComponent("blocked-server"), other = Server(store: try Store(directory: blocked))
    try FileManager.default.createDirectory(at: other.connectionFile.location.appendingPathComponent("x"), withIntermediateDirectories: true)
    other.start(port: 0)
    check(wait(until: { if case .failed = other.state { true } else { false } }), "a server nobody could find says it isn't running")
}

/// Sends text over a plain connection, piece by piece, and returns all that came back.
@MainActor
private func exchange(_ port: Int, _ pieces: [String], closing: Bool = false) -> String {
    final class Box: @unchecked Sendable { var data = Data(); var ended = false }
    let box = Box(), connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
    @Sendable func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, ended, error in
            box.data += data ?? Data()
            if ended || error != nil { box.ended = true } else { receive() }
        }
    }
    connection.start(queue: .main)
    receive()
    for (n, piece) in pieces.enumerated() {
        let last = closing && n == pieces.count - 1
        connection.send(content: Data(piece.utf8), contentContext: last ? .finalMessage : .defaultMessage, isComplete: last, completion: .contentProcessed { _ in })
        wait(0.1, until: { box.ended })
    }
    wait(until: { box.ended })
    connection.cancel()
    return String(decoding: box.data, as: UTF8.self)
}
