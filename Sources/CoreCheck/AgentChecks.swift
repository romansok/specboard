@testable import API
@testable import Core
import Foundation

/// Agents, and who owns a task.
@MainActor
func checkAgents(in dir: URL) throws {
    let folder = dir.appendingPathComponent("agents"), log = Log(directory: folder), store = try Store(directory: folder, log: log)
    let web = try store.addProject(name: "Web", key: "WEB"), other = try store.addProject(name: "Other", key: "OTH")
    var dev = try store.addAgent(projectID: web.id, name: " מפתח ", body: "## Role\n\n  secret-role \nmore")
    let qa = try store.addAgent(projectID: web.id, name: "QA")
    check(dev.name == "מפתח" && dev.summary == "secret-role" && qa.summary == "מה הסוכן עושה?" && dev.markdown == "# מפתח\n\n## Role\n\n  secret-role \nmore\n" && qa.fileName == "QA.md"
        && Agent(id: "", projectID: "", name: "", body: "# x\n---\n", created: Date(), updated: Date()).summary == "", "agents have a name and instructions")
    check(["", "a\nb", "Admin", "ADMIN ", String(repeating: "x", count: 61)].allSatisfy { name in isInvalid(refusal { try store.addAgent(projectID: web.id, name: name) }) }
        && refusal { try store.addAgent(projectID: "x", name: "a") } == .notFound("project"), "agent names that can't be used are refused")
    if case .conflict = refusal({ try store.addAgent(projectID: web.id, name: "qa") }) {} else { check(false, "agent names are unique in a project") }
    let namesake = try store.addAgent(projectID: other.id, name: "qa")
    check(store.agent(named: "qA", in: web.id)?.id == qa.id && store.agent(named: "qa", in: other.id)?.id == namesake.id && store.agents(in: web.id).map(\.id) == [dev.id, qa.id]
        && store.agents(in: web.id, matching: "SECRET").map(\.id) == [dev.id] && store.agents(in: web.id, matching: "q").map(\.id) == [qa.id], "agents are found by name and text, inside their project")
    var renamed = qa
    renamed.name = "מפתח"
    if case .conflict = refusal({ try store.update(renamed) }) {} else { check(false, "an agent can't take another's name") }
    renamed.name = "qa"
    try store.update(renamed)
    check(store.agent(qa.id)?.name == "qa" && store.agent(qa.id)!.updated > qa.updated, "an agent can change its own name's letters")
    renamed.name = "admin"
    check(isInvalid(refusal { try store.update(renamed) }) && store.agent(qa.id)?.name == "qa" && refusal { try store.deleteAgent("x") } == .notFound("agent"), "a refused rename changes nothing")

    // Owners
    let task = try store.addTask(projectID: web.id, title: "a", status: .inProgress)
    func owners() -> [Actor] { store.task(task.id)!.owners }
    try store.acting(as: .agent(dev.id)) { try store.move(task.id, to: .inProgress) }
    var edited = store.task(task.id)!
    (edited.title, edited.owners) = ("b", [.admin])
    try store.acting(as: .agent(dev.id)) { try store.update(edited) }
    check(owners().isEmpty && store.task(task.id)?.title == "b", "creating, editing and reordering don't change the owners")
    try store.acting(as: .agent(dev.id)) { try store.move(task.id, to: .done) }
    try store.move(task.id, to: .todo)
    try store.acting(as: .agent(dev.id)) { try store.move(task.id, to: .inProgress) }
    _ = refusal { try store.acting(as: .agent(qa.id)) { try store.move(task.id, to: .done, before: "x") } }
    check(owners() == [.agent(dev.id), .admin] && owners().map(store.name) == ["מפתח", "admin"], "whoever changes the status becomes an owner, once")
    _ = refusal { try store.atomically { try store.acting(as: .agent(qa.id)) { try store.move(task.id, to: .done) }; throw StoreError.notFound("x") } }
    check(owners().count == 2 && store.task(task.id)?.status == .inProgress, "an undone move leaves the owners as they were")
    let reopened = try Store(directory: folder)
    check(reopened.agents == store.agents && reopened.tasks == store.tasks && reopened.task(task.id)?.owners == owners(), "agents and owners survive a restart")
    dev = store.agent(dev.id)!
    dev.name = "dev"
    dev.body = "secret-text"
    try store.acting(as: .agent(dev.id)) { try store.update(dev) }
    check(owners().map(store.name) == ["dev", "admin"], "owners follow a new name")

    let lines = { () -> [String] in log.flush(); return (try? String(contentsOf: log.file!, encoding: .utf8))?.components(separatedBy: "\n") ?? [] }()
    check(["agent \"מפתח\": Task WEB-1 moved to done", "admin: Task WEB-1 moved to todo", "agent \"מפתח\": Agent \"מפתח\" renamed to \"dev\"", "agent \"מפתח\": Task WEB-1 edited: title",
           "agent \"מפתח\": Agent \"dev\" edited: text", "admin: Agent \"QA\" created"].allSatisfy { entry in lines.contains { $0.hasSuffix(" INFO  " + entry) } }
        && !lines.contains { $0.contains("secret") }, "the log says who did what, without the text")

    try store.acting(as: .agent(dev.id)) { try store.deleteAgent(dev.id) }
    log.flush()
    let text = try String(contentsOf: log.file!, encoding: .utf8)
    check(owners() == [.admin] && store.agent(dev.id) == nil && text.contains("agent \"dev\": Agent \"dev\" deleted"), "deleting an agent removes it from the owners")
    try store.deleteProject(web.id)
    check(store.agents.map(\.id) == [namesake.id], "deleting a project deletes its agents")
}

/// Data from version 1.5 and earlier, which had no agents or comments, and from later versions with older data.
@MainActor
func checkUpgrade(in dir: URL) throws {
    let folder = dir.appendingPathComponent("upgrade")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in ["CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL, key TEXT NOT NULL UNIQUE, next_number INTEGER NOT NULL, created REAL NOT NULL)",
                    "CREATE TABLE specs (id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE, title TEXT NOT NULL, body TEXT NOT NULL, status TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL)",
                    """
                    CREATE TABLE items (id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE, number INTEGER NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL,
                      status TEXT NOT NULL, priority INTEGER NOT NULL, kind TEXT NOT NULL, labels TEXT NOT NULL, spec_id TEXT REFERENCES specs(id) ON DELETE SET NULL,
                      position INTEGER NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, UNIQUE (project_id, number))
                    """,
                    "INSERT INTO projects VALUES ('p','אתר','WEB',2,1.5)", "INSERT INTO specs VALUES ('s','p','כניסה','גוף','ready',1.5,2.5)",
                    "INSERT INTO items VALUES ('t','p',1,'כפתור','תיאור','done',3,'bug','ui, x','s',0,1.5,2.5)", "PRAGMA user_version = 1"] { try db.run(sql) }
    }
    for _ in 1...2 {
        let store = try Store(directory: folder), task = store.task("t")
        check(store.projects.map(\.name) == ["אתר"] && store.spec("s")?.body == "גוף" && task?.title == "כפתור" && task?.labels == ["ui", "x"] && task?.specID == "s" && task?.status == .done
            && task?.updated == Date(timeIntervalSince1970: 2.5) && task?.owners == [], "older data opens unchanged")
    }
    let store = try Store(directory: folder), agent = try store.addAgent(projectID: "p", name: "a")
    try store.acting(as: .agent(agent.id)) { try store.move("t", to: .todo) }
    check(try Store(directory: folder).task("t")?.owners == [.agent(agent.id)], "older data can get agents")

    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in ["DROP TABLE comments", "DROP TABLE task_changes", "PRAGMA user_version = 2"] { try db.run(sql) }
    }
    let from2 = try Store(directory: folder)
    try from2.addComment(to: "t", body: "x")
    check(try from2.agents == store.agents && from2.tasks == store.tasks && Store(directory: folder).comments.count == 1, "data from 1.6 opens unchanged and can get comments")

    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in ["DROP TABLE task_changes", "PRAGMA user_version = 3"] { try db.run(sql) }
    }
    let from3 = try Store(directory: folder)
    check(try from3.changes(of: "t").isEmpty && from3.comments == from2.comments, "data from 1.8 opens unchanged, with an empty log")
    try from3.move("t", to: .done)
    check(try from3.changes(of: "t").map(\.field) == [.status], "older data can get a log")
}

/// Agents through the API.
@MainActor
func checkAgentRequests(in dir: URL) throws {
    let store = try Store(directory: dir.appendingPathComponent("agent-api")), router = Router(store: store)
    func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, as agent: String? = nil, query: [String: String] = [:]) -> (status: Int, json: [String: Any], list: [[String: Any]]) {
        var headers = ["host": "127.0.0.1"]
        headers["x-specboard-agent"] = agent
        let response = router.respond(to: Request(method: method, path: ["v1"] + path.split(separator: "/").map(String.init), query: query, headers: headers,
                                                  body: body.map { try! JSONSerialization.data(withJSONObject: $0) } ?? Data()))
        return (response.status, response.json as? [String: Any] ?? [:], response.json as? [[String: Any]] ?? [])
    }
    func message(_ json: [String: Any]) -> String { (json["error"] as? [String: String])?["message"] ?? "" }
    let web = try store.addProject(name: "Web", key: "WEB"), other = try store.addProject(name: "Other", key: "OTH")
    check(message(call("GET", "projects", as: "dev").json).contains("no agents yet"), "API says when there are no agents")
    let made = call("POST", "projects/WEB/agents", ["name": "מפתח", "body": "role\nmore"]), id = made.json["id"] as? String ?? ""
    let listed = call("GET", "projects/web/agents", query: ["search": "role"]).list
    check(made.status == 201 && made.json["projectId"] as? String == web.id && call("GET", "agents/\(id)").json["body"] as? String == "role\nmore" && listed.count == 1 && listed[0]["summary"] as? String == "role" && listed[0]["body"] == nil,
          "API creates, reads and lists agents")
    check([["name": "x"], ["body": "x"], ["name": "admin", "body": ""], ["name": "x", "body": "", "color": ""]].allSatisfy { call("POST", "projects/WEB/agents", $0).status == 400 }
        && call("POST", "projects/WEB/agents", ["name": "מפתח", "body": ""]).status == 409 && call("GET", "agents/x").status == 404 && call("PUT", "agents/\(id)").status == 405
        && call("GET", "projects/WEB/agents", query: ["status": "x"]).status == 400, "API explains mistakes about agents")
    let edit = call("PATCH", "agents/\(id)", ["name": "dev", "body": "new", "ifUpdatedAt": made.json["updatedAt"]!])
    check(edit.status == 200 && edit.json["name"] as? String == "dev" && edit.json["body"] as? String == "new"
        && call("PATCH", "agents/\(id)", ["body": "late", "ifUpdatedAt": made.json["updatedAt"]!]).status == 409 && store.agent(id)?.body == "new", "API edits agents without losing newer text")

    _ = try store.addAgent(projectID: web.id, name: "בודק")
    let encoded = "בודק".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    let task = call("POST", "projects/WEB/tasks", ["title": "a", "status": "backlog"], as: "DEV")
    check(task.status == 201 && (task.json["owners"] as? [String]) == [], "a new task has no owners")
    let owners = [call("PATCH", "tasks/WEB-1", ["status": "todo", "title": "b"], as: "dev"), call("PATCH", "tasks/WEB-1", ["status": "done"], as: encoded), call("PATCH", "tasks/WEB-1", ["status": "todo"])].map { $0.json["owners"] as? [String] }
    check(owners == [["dev"], ["dev", "בודק"], ["dev", "בודק", "admin"]], "API adds whoever changed the status to the owners")
    _ = try store.addTask(projectID: web.id, title: "free")
    check(["Dev", "admin", "בודק"].allSatisfy { call("GET", "projects/WEB/tasks", query: ["owner": $0]).list.count == 1 } && call("GET", "projects/WEB/tasks", query: ["owner": "x"]).list.isEmpty, "API finds tasks by owner")
    let stranger = call("PATCH", "tasks/WEB-1", ["status": "done"], as: "ghost"), elsewhere = call("POST", "projects/OTH/tasks", ["title": "x"], as: "dev")
    check(stranger.status == 400 && message(stranger.json).contains("The agents are: dev, בודק") && elsewhere.status == 400 && call("GET", "tasks/WEB-1", as: "admin").status == 400
        && store.tasks(linkedTo: "").isEmpty && store.column(.todo, in: web.id).count == 2 && store.column(.todo, in: other.id).isEmpty, "API refuses agents that aren't in the project")
    check(call("GET", "projects", as: "dev").status == 200 && call("GET", "nothing", as: "ghost").status == 404 && call("DELETE", "agents/\(id)", as: "dev").status == 204 && store.agent(id) == nil, "API deletes agents")
}
