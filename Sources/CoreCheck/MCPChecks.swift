@testable import API
import Core
import Foundation
@testable import Interface
@testable import MCP

/// The MCP server, talking to a real API server the way an assistant's program does.
@MainActor
func checkMCP(in dir: URL) throws {
    let folder = dir.appendingPathComponent("mcp"), store = try Store(directory: folder), api = Server(store: store)
    let mcp = MCPServer(app: AppConnection(folder: folder), version: "1.0")
    func raw(_ message: Data) -> [String: Any]? {
        final class Box: @unchecked Sendable { var data: Data?; var done = false }
        let box = Box()
        Task { box.data = await mcp.answer(message); box.done = true }
        wait(20, until: { box.done })
        check(box.data?.contains(0x0A) != true, "an answer is one line", quietly: true)
        return box.data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    func ask(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        raw(try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params])) ?? [:]
    }
    func result(_ answer: [String: Any]) -> [String: Any] { answer["result"] as? [String: Any] ?? [:] }
    func code(_ answer: [String: Any]?) -> Int? { (answer?["error"] as? [String: Any])?["code"] as? Int }
    func call(_ tool: String, _ arguments: [String: Any] = [:]) -> (json: Any?, text: String, isError: Bool) {
        // Works as the agent of these checks, except where a check says otherwise.
        let needsAgent = arguments["actingAs"] == nil && Tool.all.first { $0.name == tool }!.arguments.contains { $0.place == .caller && $0.isRequired }
        let arguments = needsAgent ? arguments.merging(["actingAs": "בודק 1"]) { $1 } : arguments
        let result = result(ask("tools/call", ["name": tool, "arguments": arguments.filter { !($0.key == "actingAs" && $0.value is NSNull) }]))
        let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8)), text, result["isError"] as? Bool ?? true)
    }
    func object(_ tool: String, _ arguments: [String: Any]) -> [String: Any] { call(tool, arguments).json as? [String: Any] ?? [:] }
    func titles(_ tool: String, _ arguments: [String: Any]) -> [String] { (call(tool, arguments).json as? [[String: Any]] ?? []).compactMap { $0["title"] as? String } }

    // Protocol: revisions with a handshake, then the current one
    let hello = result(ask("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "x", "version": "1"]]))
    check(hello["protocolVersion"] as? String == "2025-06-18" && (hello["capabilities"] as? [String: Any])?["tools"] != nil && (hello["serverInfo"] as? [String: Any])?["version"] as? String == "1.0"
        && result(ask("initialize", ["protocolVersion": "1999-01-01"]))["protocolVersion"] as? String == "2025-11-25", "MCP handshake agrees on a version")
    check(ask("ping")["result"] != nil && raw(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil, "MCP ping and notifications")
    func meta(_ version: String) -> [String: Any] { ["_meta": ["io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientCapabilities": [String: Any]()]] }
    let found = result(ask("server/discover", meta("2026-07-28"))), list = result(ask("tools/list", meta("2026-07-28")))
    check(found["supportedVersions"] as? [String] == ["2026-07-28"] && [found, list].allSatisfy { $0["resultType"] as? String == "complete" && $0["ttlMs"] is Int && $0["cacheScope"] != nil && $0["_meta"] != nil }, "MCP current revision")
    let old = ask("tools/list", meta("1900-01-01"))
    check(code(old) == -32022 && ((old["error"] as? [String: Any])?["data"] as? [String: Any])?["supported"] as? [String] == ["2026-07-28"]
        && code(ask("tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28"]])) == -32602 && code(ask("server/discover")) == -32602, "MCP refuses unknown versions and incomplete requests")
    check(code(raw(Data("{".utf8))) == -32700 && code(raw(Data("[]".utf8))) == -32600 && code(ask("nothing")) == -32601 && code(ask("nothing", meta("2026-07-28"))) == -32601
        && code(ask("tools/call", ["name": "delete_task"])) == -32602 && code(ask("tools/call", ["name": "list_projects", "arguments": [1]])) == -32602, "MCP reports broken requests")

    // What is offered
    let tools = result(ask("tools/list"))["tools"] as? [[String: Any]] ?? [], names = tools.compactMap { $0["name"] as? String }
    check(names == Tool.all.map(\.name) && Set(names).count == 21 && !names.contains { $0.contains("delete") }
        && Set(Tool.all.map(\.method.rawValue)) == ["GET", "POST", "PATCH", "PUT"], "MCP offers no way to delete")
    check(Tool.all.allSatisfy { tool in
        let used = Set(tool.path.filter { $0.hasPrefix("{") }.map { String($0.dropFirst().dropLast()) })
        return used == Set(tool.arguments.filter { $0.place == .path }.map(\.name)) && Set(tool.arguments.map(\.name)).count == tool.arguments.count
            && tool.arguments.filter { $0.place == .path }.allSatisfy(\.isRequired) && (tool.replacedText == nil || tool.arguments.contains { $0.name == "ifUpdatedAt" })
    }, "MCP tools are described consistently")

    let instructions = ProjectInstructions.text(projectKey: "WEB")
    let builtIn = [Agent.template, Spec.template, instructions] + Tool.all.map { "\($0.json)" }
    check(!builtIn.contains { $0.range(of: #"\p{Hebrew}"#, options: .regularExpression) != nil || $0.contains("Hebrew") }, "templates, instructions and tools are in English and don't assume Hebrew")
    let named = Set(instructions.split(separator: "`").map(String.init).filter { $0.contains("_") && !$0.contains(" ") })
    check(named.count >= 5 && named.isSubset(of: names + Status.allCases.map(\.rawValue)) && ["list_specs", "get_spec", "create_spec", "update_spec", "update_task", "list_agents", "get_agent", "list_reusable_agents", "assign_agent", "create_agent", "create_reusable_agent"].allSatisfy(named.contains)
        && (SpecStatus.allCases.map(\.rawValue) + ["done", "wont_do", "in_progress"]).allSatisfy { instructions.contains("`\($0)`") } && instructions.contains("**WEB**") && ProjectInstructions.text(projectKey: nil).contains("{KEY}"), "the CLAUDE.md instructions name only tools and statuses that exist")

    // The app is closed, then something else is at its address, then it opens
    let closed = call("list_projects")
    check(closed.isError && closed.text.contains("isn't open"), "MCP says when the app was never opened")
    try ConnectionFile(in: folder).write(URL(string: "http://127.0.0.1:1/v1")!)
    check(call("list_projects").text.contains("isn't open"), "MCP says when the app is closed")
    try ConnectionFile(in: folder).write(URL(string: "http://example.com/v1")!)
    check(call("list_projects").text.contains("isn't open"), "MCP never leaves this Mac")
    api.start(port: 0)
    guard wait(until: { if case .running = api.state { true } else { false } }) else { return check(false, "server starts") }

    let project = object("create_project", ["name": "אתר", "key": "WEB"])
    check(project["key"] as? String == "WEB" && store.projects.map(\.name) == ["אתר"] && object("rename_project", ["project": "WEB", "name": "אתר חדש"])["name"] as? String == "אתר חדש"
        && (call("list_projects").json as? [[String: Any]])?.count == 1, "MCP projects")
    // Agents
    let agent = object("create_agent", ["project": "WEB", "name": "בודק 1", "body": "## Role\nchecks"]), agentID = agent["id"] as? String ?? ""
    let listed = call("list_agents", ["project": "WEB", "actingAs": "בודק 1"]).json as? [[String: Any]]
    check(listed?.first?["summary"] as? String == "checks" && object("get_agent", ["agent": agentID])["body"] as? String == "## Role\nchecks", "MCP creates and reads agents")
    let unread = call("update_agent", ["agent": agentID, "body": "x"])
    check(unread.isError && unread.text.contains("ifUpdatedAt") && object("update_agent", ["agent": agentID, "body": "new", "ifUpdatedAt": agent["updatedAt"]!])["updatedAt"] != nil && store.agent(agentID)?.body == "new", "MCP edits agents it has read")
    let nameless = call("create_task", ["project": "WEB", "title": "x", "actingAs": NSNull()]), ghost = call("create_task", ["project": "WEB", "title": "x", "actingAs": "ghost"])
    check(nameless.isError && nameless.text.contains("\"actingAs\" is required") && ghost.isError && ghost.text.contains("The agents are: בודק 1") && call("list_tasks", ["project": "WEB", "actingAs": "admin"]).isError && store.tasks.isEmpty,
          "MCP work on tasks needs an agent of the project")
    let reusable = object("create_reusable_agent", ["name": "reviewer", "category": "Quality", "body": "reviews"]), reusableID = reusable["id"] as? String ?? ""
    let before = call("list_agents", ["project": "WEB"]).json as? [[String: Any]] ?? [], assigned = object("assign_agent", ["project": "WEB", "agent": reusableID])
    let types = (call("list_agents", ["project": "WEB"]).json as? [[String: Any]] ?? []).map { $0["type"] as? String }
    check(before.count == 1 && assigned["projects"] as? [String] == ["WEB"] && types == ["project", "reusable"] && (call("list_reusable_agents", ["search": "REVIEW", "actingAs": "reviewer"]).json as? [[String: Any]])?.first?["summary"] as? String == "reviews"
        && call("assign_agent", ["project": "WEB", "agent": agentID]).text.contains("Only reusable agents"), "MCP creates, finds and assigns reusable agents")
    let review = object("update_agent", ["agent": reusableID, "category": "Review"])["category"] as? String
    check(reusable["category"] as? String == "Quality" && review == "Review" && (call("list_reusable_agents", ["category": "review"]).json as? [Any])?.count == 1 && (call("list_reusable_agents", ["category": "Quality"]).json as? [Any])?.isEmpty == true
        && call("create_reusable_agent", ["name": "x", "body": "x"]).text.contains("\"category\" is required") && object("update_agent", ["agent": reusableID, "category": NSNull()])["category"] is NSNull, "MCP keeps reusable agents in categories")
    try store.deleteAgent(reusableID)
    check(Tool.all.allSatisfy { $0.arguments.filter { $0.place == .caller }.count == 1 }, "every MCP tool can be used in an agent's name")
    let size = (try? JSONSerialization.data(withJSONObject: Tool.all.map(\.json)))?.count ?? .max
    check(size < 18_000, "the MCP tools stay short, since an assistant may load all of them (\(size) bytes)")

    let spec = object("create_spec", ["project": "WEB", "title": "כניסה", "body": "א\n🚀", "status": "ready"]), specID = spec["id"] as? String ?? ""
    check(object("get_spec", ["spec": specID])["body"] as? String == "א\n🚀" && titles("list_specs", ["project": "WEB", "status": "ready", "search": "כניסה"]) == ["כניסה"]
        && titles("list_specs", ["project": "WEB", "status": "draft"]).isEmpty, "MCP creates and reads specs")
    let task = object("create_task", ["project": "WEB", "title": "a+b & c", "description": "d", "priority": "high", "type": "bug", "labels": ["x"], "specIds": [specID]])
    _ = call("create_task", ["project": "WEB", "title": "second"])
    check(task["key"] as? String == "WEB-1" && task["priority"] as? String == "high" && object("get_task", ["task": "web-1"])["specIds"] as? [String] == [specID]
        && titles("list_tasks", ["project": "WEB", "search": "a+b & c", "specId": specID, "status": "todo"]) == ["a+b & c"], "MCP creates, reads and finds tasks")
    _ = call("update_task", ["task": "WEB-2", "before": "WEB-1"])
    let ordered = titles("list_tasks", ["project": "WEB"])
    _ = call("update_task", ["task": "WEB-2", "before": NSNull()])
    let moved = object("update_task", ["task": "WEB-1", "status": "done", "specIds": [String](), "labels": [String]()])
    check(ordered == ["second", "a+b & c"] && moved["status"] as? String == "done" && (moved["specIds"] as? [String]) == [] && store.column(.done, in: store.projects[0].id).count == 1, "MCP moves and edits tasks")

    let offered = Tool.all.filter { ["list_tasks", "create_task", "update_task"].contains($0.name) }.map { tool in tool.arguments.first { $0.name == "status" }?.schema["enum"] as? [String] }
    check(offered == Array(repeating: ["backlog", "todo", "in_progress", "done", "wont_do"], count: 3) && object("update_task", ["task": "WEB-2", "status": "wont_do", "labels": ["later", "ui"]])["labels"] as? [String] == ["later", "ui"]
        && titles("list_tasks", ["project": "WEB", "status": "wont_do"]) == ["second"] && titles("list_tasks", ["project": "WEB", "search": "later"]) == ["second"], "MCP supports Won't Do and labels")

    check(object("get_task", ["task": "WEB-1"])["owners"] as? [String] == ["בודק 1"] && titles("list_tasks", ["project": "WEB", "owner": "בודק 1", "status": "wont_do"]) == ["second"], "MCP makes the agent an owner of tasks it moves")

    let comment = object("add_comment", ["task": "WEB-1", "body": "@admin מוכן?"]), nameless2 = call("add_comment", ["task": "WEB-1", "body": "x", "actingAs": NSNull()])
    try store.addComment(to: store.tasks[0].id, body: "כן")
    let talk = call("list_comments", ["task": "WEB-1"]).json as? [[String: Any]] ?? []
    check(comment["author"] as? String == "בודק 1" && nameless2.isError && talk.map { $0["author"] as? String } == ["בודק 1", "admin"] && talk.map { $0["body"] as? String } == ["@admin מוכן?", "כן"], "MCP lets an agent talk on a task")

    let entries = call("list_task_changes", ["task": "WEB-1"]).json as? [[String: Any]] ?? []
    check(entries.last { $0["field"] as? String == "status" }?["to"] as? String == "done" && entries.allSatisfy { $0["author"] as? String == "בודק 1" }, "MCP reads a task's log")

    // Protection of text the person wrote
    let blind = call("update_spec", ["spec": specID, "body": "new"])
    check(blind.isError && blind.text.contains("ifUpdatedAt") && call("update_task", ["task": "WEB-1", "description": "x"]).isError && store.spec(specID)?.body == "א\n🚀", "MCP can't replace text it didn't read")
    var edited = store.spec(specID)!
    edited.body = "written by the person"
    try store.update(edited)
    let late = call("update_spec", ["spec": specID, "body": "new", "ifUpdatedAt": spec["updatedAt"]!])
    check(late.isError && late.text.contains("Read it again") && store.spec(specID)?.body == "written by the person", "MCP can't overwrite a newer edit")
    let fresh = object("get_spec", ["spec": specID])["updatedAt"]!
    check(!call("update_spec", ["spec": specID, "body": "new", "ifUpdatedAt": fresh]).isError && store.spec(specID)?.body == "new" && object("update_spec", ["spec": specID, "status": "implemented"])["status"] as? String == "implemented", "MCP edits a spec")

    // Ticking a box without sending the whole text
    try store.update({ var spec = store.spec(specID)!; spec.body = "- [ ] a\n- [ ] b"; return spec }())
    let ticked = object("update_spec", ["spec": specID, "edits": [["find": "- [ ] b", "replace": "- [x] b"]]]), missed = call("update_spec", ["spec": specID, "edits": [["find": "- [ ] b", "replace": "- [x] b"]]])
    check(ticked["updatedAt"] == nil && ticked["body"] == nil && missed.isError && missed.text.contains("read it again") && store.spec(specID)?.body == "- [ ] a\n- [x] b"
        && object("update_agent", ["agent": agentID, "edits": [["find": "new", "replace": "newer"]]])["id"] != nil && store.agent(agentID)?.body == "newer", "MCP edits part of a text it doesn't send in full")

    // Answers don't repeat what the assistant has or didn't ask for
    let long = String(repeating: "long text ", count: 50), record = object("get_task", ["task": "WEB-2"])
    let wrote = object("update_task", ["task": "WEB-2", "description": long, "ifUpdatedAt": record["updatedAt"]!]), again = call("update_task", ["task": "WEB-2", "description": long + "!", "ifUpdatedAt": wrote["updatedAt"]!])
    let titled = object("update_task", ["task": "WEB-2", "title": "second"]), known = Set(titled.keys)
    check(wrote["description"] == nil && !again.isError && titled["description"] == nil && titled["updatedAt"] == nil && known.isSuperset(of: ["key", "title", "status"]) && record["description"] as? String == "" && object("get_task", ["task": "WEB-2"])["description"] as? String == long + "!",
          "MCP answers to changes leave out the text, and its time when the assistant didn't write it")
    func values(_ arguments: [String: Any]) -> [String] { (call("list_task_changes", arguments).json as? [[String: Any]] ?? []).filter { $0["field"] as? String == "description" }.compactMap { $0["to"] as? String } }
    check(values(["task": "WEB-2"]).map(\.count) == [201, 201] && values(["task": "WEB-2", "text": "full"]) == [long, long + "!"] && call("list_task_changes", ["task": "WEB-2", "text": "x"]).isError, "MCP shortens a task's log unless asked for all of it")
    func keys(_ tool: String, _ arguments: [String: Any]) -> Set<String> { Set((call(tool, arguments).json as? [[String: Any]])?.first.map { Array($0.keys) } ?? []) }
    let taskKeys = keys("list_tasks", ["project": "WEB"]), specKeys = keys("list_specs", ["project": "WEB"]), agentKeys = keys("list_agents", ["project": "WEB"])
    check(taskKeys.isDisjoint(with: ["id", "projectId", "description", "specId"]) && taskKeys.isSuperset(of: ["key", "title", "status", "specIds", "owners"]) && specKeys.contains("id") && specKeys.isDisjoint(with: ["projectId", "body"])
        && agentKeys.isSuperset(of: ["id", "name", "summary", "type"]) && agentKeys.isDisjoint(with: ["projectId", "body"]) && keys("list_comments", ["task": "WEB-1"]) == ["author", "body", "createdAt"], "MCP lists have what is needed to choose, and no long texts")
    _ = call("update_task", ["task": "WEB-2", "status": "wont_do"])

    // Mistakes come back as text the assistant can act on
    let mistakes: [(String, [String: Any], String)] = [
        ("get_task", [:], "\"task\" is required"), ("get_task", ["task": 5], "must be a string"), ("get_task", ["task": ""], "must be a string"), ("get_task", ["task": "WEB-9"], "no longer exists"),
        ("get_task", ["task": "../projects"], "slash"), ("get_task", ["task": ".."], "slash"), ("create_task", ["project": "WEB", "titel": "x"], "Unknown argument \"titel\""), ("create_task", ["project": "WEB"], "\"title\" is required"),
        ("create_task", ["project": "WEB", "title": "x", "status": "Done"], "must be one of"), ("list_tasks", ["project": "NO"], "no longer exists"), ("create_project", ["name": "x", "key": "WEB"], "already in use"),
    ]
    check(mistakes.allSatisfy { tool, arguments, expected in let answer = call(tool, arguments); return answer.isError && answer.text.contains(expected) } && store.tasks.count == 2 && store.projects.count == 1, "MCP explains mistakes")
}
