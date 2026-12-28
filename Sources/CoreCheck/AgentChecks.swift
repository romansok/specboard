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
    check(dev.name == "מפתח" && dev.summary == "secret-role" && qa.summary == "What does this agent do?" && dev.markdown == "# מפתח\n\n## Role\n\n  secret-role \nmore\n" && qa.fileName == "QA.md"
        && Agent(id: "", scope: .project(""), name: "", body: "# x\n---\n", created: Date(), updated: Date()).summary == "", "agents have a name and instructions")
    check(["", "a\nb", "Admin", "ADMIN ", String(repeating: "x", count: 61)].allSatisfy { name in isInvalid(refusal { try store.addAgent(projectID: web.id, name: name) }) }
        && refusal { try store.addAgent(projectID: "x", name: "a") } == .notFound("project"), "agent names that can't be used are refused")
    if case .conflict = refusal({ try store.addAgent(projectID: web.id, name: "qa") }) {} else { check(false, "agent names are unique in a project") }
    let namesake = try store.addAgent(projectID: other.id, name: "qa")
    check(qa.isNamed("qA") && store.agents(in: other.id) == [namesake] && store.agents(in: web.id).map(\.id) == [dev.id, qa.id]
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

/// The link to a spec as it was when a task could have only one.
private let oldLinks = [
    "ALTER TABLE items ADD COLUMN spec_id TEXT REFERENCES specs(id) ON DELETE SET NULL",
    "UPDATE items SET spec_id=(SELECT spec_id FROM task_specs WHERE task_id=items.id)", "DROP TABLE task_specs",
]

/// The agents table as it was before there were reusable agents.
private let oldAgents = oldLinks + [
    "CREATE TABLE old (id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE, name TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, UNIQUE (project_id, name))",
    "INSERT INTO old SELECT id,project_id,name,body,created,updated FROM agents", "DROP TABLE agent_projects", "DROP TABLE agents", "ALTER TABLE old RENAME TO agents",
]

/// Agents that work in several projects.
@MainActor
func checkReusableAgents(in dir: URL) throws {
    let folder = dir.appendingPathComponent("reusable"), store = try Store(directory: folder)
    let web = try store.addProject(name: "Web", key: "WEB"), app = try store.addProject(name: "App", key: "APP")
    let reviewer = try store.addReusableAgent(name: "reviewer", body: "reviews"), id = reviewer.id
    let dev = try store.addAgent(projectID: web.id, name: "dev")
    func isConflict(_ error: StoreError?) -> Bool { if case .conflict = error { true } else { false } }
    func reopened() throws -> Bool { try Store(directory: folder).agents == store.agents }
    check(try reviewer.scope == .reusable(in: []) && store.reusableAgents == [reviewer] && store.agents(in: web.id) == [dev] && reopened(), "a new reusable agent is in no project")

    try store.assignAgent(id, to: web.id)
    try store.assignAgent(id, to: app.id)
    try store.assignAgent(id, to: web.id)
    check(try store.agent(id)?.scope == .reusable(in: [web.id, app.id]) && store.agents(in: web.id).map(\.name) == ["dev", "reviewer"] && store.agents(in: app.id).map(\.name) == ["reviewer"]
        && store.agents(in: web.id, matching: "reviews").map(\.id) == [id] && store.agent(id)?.updated == reviewer.updated && reopened(), "a reusable agent works in the projects it is assigned to")
    check(isInvalid(refusal { try store.assignAgent(dev.id, to: app.id) }) && isInvalid(refusal { try store.unassignAgent(dev.id, from: web.id) }) && refusal { try store.assignAgent("x", to: app.id) } == .notFound("agent")
        && refusal { try store.assignAgent(id, to: "x") } == .notFound("project") && store.agent(dev.id)?.scope == .project(web.id), "a project agent can't be assigned")

    // Names
    let second = try store.addReusableAgent(name: "DEV")
    check(isConflict(refusal { try store.addAgent(projectID: web.id, name: "Reviewer") }) && isConflict(refusal { try store.addReusableAgent(name: "REVIEWER") }) && isConflict(refusal { try store.assignAgent(second.id, to: web.id) })
        && isConflict(refusal { try store.makeAgentReusable(dev.id) }), "a name points to one agent in a project")
    var renamed = store.agent(id)!
    (renamed.name, renamed.scope) = ("dev", .project(app.id))
    check(isConflict(refusal { try store.update(renamed) }) && store.agent(id)?.name == "reviewer", "a reusable agent can't take a name used in one of its projects")
    renamed.name = "בודק"
    try store.update(renamed)
    check(try store.agent(id)?.name == "בודק" && store.agent(id)?.scope == .reusable(in: [web.id, app.id]) && reopened(), "editing an agent doesn't change where it works")
    try store.deleteAgent(second.id)

    // Work is kept when the agent leaves
    let task = try store.addTask(projectID: web.id, title: "a")
    try store.acting(as: .agent(id)) { try store.move(task.id, to: .done); try store.addComment(to: task.id, body: "x") }
    try store.unassignAgent(id, from: web.id)
    try store.unassignAgent(id, from: web.id)
    check(try store.agents(in: web.id) == [dev] && store.task(task.id)?.owners == [.agent(id)] && store.comments(on: task.id).map(\.author) == ["בודק"] && reopened(), "unassigning an agent keeps what it did")

    try store.acting(as: .agent(dev.id)) { try store.move(task.id, to: .todo) }
    try store.makeAgentReusable(dev.id)
    try store.makeAgentReusable(dev.id)
    check(try store.agent(dev.id)?.scope == .reusable(in: [web.id]) && store.task(task.id)?.owners == [.agent(id), .agent(dev.id)] && reopened(), "a project agent can become reusable, with everything it did")
    try store.assignAgent(dev.id, to: app.id)
    _ = refusal { try store.atomically { try store.unassignAgent(dev.id, from: app.id); throw StoreError.notFound("x") } }
    check(store.agent(dev.id)?.scope == .reusable(in: [web.id, app.id]), "an undone change leaves the assignments as they were")
    try store.deleteProject(web.id)
    check(try store.agent(dev.id)?.scope == .reusable(in: [app.id]) && reopened(), "deleting a project keeps its reusable agents")
    try store.deleteAgent(dev.id)
    try store.deleteAgent(id)
    check(try store.agents(in: app.id).isEmpty && reopened(), "deleting a reusable agent removes it from every project")
}

/// The categories that reusable agents are kept in.
@MainActor
func checkAgentCategories(in dir: URL) throws {
    let folder = dir.appendingPathComponent("categories"), log = Log(directory: folder), store = try Store(directory: folder, log: log)
    let web = try store.addProject(name: "Web", key: "WEB"), dev = try store.addAgent(projectID: web.id, name: "dev")
    func groups() -> [String] { store.reusableAgents.byCategory.map { "\($0.name ?? "-"): \($0.agents.map(\.name).joined(separator: ","))" } }
    func reopened() throws -> Bool { try Store(directory: folder).agents == store.agents }
    let a = try store.addReusableAgent(name: "a"), b = try store.addReusableAgent(name: "b", category: " Testing "), c = try store.addReusableAgent(name: "c", category: "Design")
    let d = try store.addReusableAgent(name: "d", category: "TESTING")
    check(try groups() == ["Design: c", "Testing: b,d", "-: a"] && store.agentCategoryNames == ["Design", "Testing"] && dev.category == nil && reopened(), "reusable agents are grouped by category, whatever its capital letters")
    try store.setCategory("design", of: [a.id])
    check(try groups() == ["Design: a,c", "Testing: b,d"] && store.agent(a.id)?.updated == a.updated && reopened(), "an agent moves to an existing category")
    try store.setCategory("testing", of: [b.id, d.id])
    check(try groups() == ["Design: a,c", "testing: b,d"] && reopened(), "a category can change its own name's letters")
    try store.setCategory("עיצוב", of: [c.id, a.id])
    check(try groups() == ["testing: b,d", "עיצוב: a,c"] && reopened(), "moving all its agents renames a category")
    try store.setCategory("Testing", of: [c.id, a.id])
    check(groups() == ["testing: a,b,c,d"], "two categories can become one")
    let before = store.agents
    check(["", " ", "a\nb", String(repeating: "x", count: 61)].allSatisfy { name in isInvalid(refusal { try store.setCategory(name, of: [a.id]) }) && isInvalid(refusal { try store.addReusableAgent(name: "e", category: name) }) }
        && isInvalid(refusal { try store.setCategory("x", of: [a.id, dev.id]) }) && refusal { try store.setCategory("x", of: [a.id, "x"]) } == .notFound("agent") && store.agents == before, "a category that can't be used changes nothing")
    var edited = store.agent(a.id)!
    (edited.body, edited.category) = ("new", "other")
    try store.update(edited)
    check(store.agent(a.id)?.body == "new" && store.agent(a.id)?.category == "testing" && store.reusableAgents.filter { $0.matches(search: "TEST") }.count == 4, "editing an agent keeps its category, and searching finds it")
    _ = refusal { try store.atomically { try store.setCategory(nil, of: [a.id]); throw StoreError.notFound("x") } }
    check(store.agent(a.id)?.category == "testing", "an undone change leaves the category as it was")
    try store.setCategory(nil, of: [a.id, b.id, c.id, d.id])
    try store.makeAgentReusable(dev.id)
    check(try groups() == ["-: dev,a,b,c,d"] && reopened(), "removing a category keeps its agents")
    log.flush()
    let text = try String(contentsOf: log.file!, encoding: .utf8)
    check(text.contains("admin: Agent \"a\" moved to the category \"Design\"") && text.contains("admin: Agent \"a\" removed from its category"), "the log says when an agent changes category")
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
        check(store.projects.map(\.name) == ["אתר"] && store.spec("s")?.body == "גוף" && task?.title == "כפתור" && task?.labels == ["ui", "x"] && task?.specIDs == ["s"] && task?.status == .done
            && task?.updated == Date(timeIntervalSince1970: 2.5) && task?.owners == [], "older data opens unchanged")
    }
    let store = try Store(directory: folder), agent = try store.addAgent(projectID: "p", name: "a")
    try store.acting(as: .agent(agent.id)) { try store.move("t", to: .todo) }
    check(try Store(directory: folder).task("t")?.owners == [.agent(agent.id)], "older data can get agents")

    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in oldAgents + ["DROP TABLE comments", "DROP TABLE task_changes", "PRAGMA user_version = 2"] { try db.run(sql) }
    }
    let from2 = try Store(directory: folder)
    try from2.addComment(to: "t", body: "x")
    check(try from2.agents == store.agents && from2.tasks == store.tasks && Store(directory: folder).comments.count == 1, "data from 1.6 opens unchanged and can get comments")

    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in oldAgents + ["DROP TABLE task_changes", "PRAGMA user_version = 3"] { try db.run(sql) }
    }
    let from3 = try Store(directory: folder)
    check(try from3.changes(of: "t").isEmpty && from3.comments == from2.comments, "data from 1.8 opens unchanged, with an empty log")
    try from3.move("t", to: .done)
    check(try from3.changes(of: "t").map(\.field) == [.status], "older data can get a log")

    try from3.acting(as: .agent(agent.id)) { try from3.addComment(to: "t", body: "y") }
    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in oldAgents + ["PRAGMA user_version = 4"] { try db.run(sql) }
    }
    let from4 = try Store(directory: folder)
    check(try from4.agents == from3.agents && from4.tasks == from3.tasks && from4.task("t")?.owners.contains(.agent(agent.id)) == true && from4.comments == from3.comments && from4.changes(of: "t") == from3.changes(of: "t"), "data from 1.9 opens unchanged")
    try from4.makeAgentReusable(agent.id)
    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in oldLinks + ["ALTER TABLE agents DROP COLUMN category", "PRAGMA user_version = 5"] { try db.run(sql) }
    }
    let from5 = try Store(directory: folder)
    check(from5.agents == from4.agents && from5.tasks == from4.tasks && from5.comments == from4.comments, "data from 1.10 opens unchanged, without categories")
    try from5.setCategory("x", of: [agent.id])
    check(try Store(directory: folder).agent(agent.id)?.category == "x", "older reusable agents can get a category")
    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in oldLinks + ["PRAGMA user_version = 6"] { try db.run(sql) }
    }
    let from6 = try Store(directory: folder), added = try from6.addSpec(projectID: "p", title: "x")
    var linked = from6.task("t")!
    let before = linked.specIDs
    linked.specIDs.append(added.id)
    try from6.update(linked)
    check(try before == ["s"] && Store(directory: folder).task("t")?.specIDs == ["s", added.id], "data from 1.15 keeps its links, and its tasks can get more specs")
    var renamed = from4.agent(agent.id)!
    renamed.name = "b"
    try from4.update(renamed)
    check(try Store(directory: folder).comments.last?.author == "b", "links to agents still work after an upgrade")
    try from4.deleteAgent(agent.id)
    let after = try Store(directory: folder)
    check(after.agents.isEmpty && after.task("t")?.owners == [.admin] && after.comments.last?.author == "b", "deleting still follows the links after an upgrade")
    do {
        let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
        for sql in ["PRAGMA foreign_keys = OFF", "INSERT INTO agents (id,project_id,name,body,created,updated) VALUES ('x','gone','x','',1,1)"] + oldAgents + ["PRAGMA user_version = 4"] { try db.run(sql) }
    }
    check((try? Store(directory: folder)) == nil, "data that can't be upgraded isn't opened")
    let kept = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
    check(try kept.run("PRAGMA user_version").first?["user_version"]?.integer == 4 && kept.run("SELECT * FROM agents").count == 1 && (try? kept.run("SELECT * FROM agent_projects")) == nil, "a failed upgrade leaves the data as it was")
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

    // Reusable agents
    let shared = call("POST", "agents", ["name": "reviewer", "body": "reviews"]), sharedID = shared.json["id"] as? String ?? "", place = "projects/OTH/agents/\(sharedID)"
    check(shared.status == 201 && shared.json["type"] as? String == "reusable" && shared.json["projectId"] is NSNull && (shared.json["projects"] as? [String]) == [] && made.json["type"] as? String == "project" && (made.json["projects"] as? [String]) == ["WEB"]
        && call("GET", "agents").list.count == 1 && call("GET", "agents", query: ["search": "nope"]).list.isEmpty && call("GET", "projects/OTH/agents").list.isEmpty, "API creates and lists reusable agents")
    let early = call("POST", "projects/OTH/tasks", ["title": "x"], as: "reviewer")
    let assigned = [call("PUT", place), call("PUT", place)]
    check(early.status == 400 && message(early.json).contains("not assigned to this project") && assigned.allSatisfy { $0.status == 200 && ($0.json["projects"] as? [String]) == ["OTH"] }
        && call("GET", "projects/oth/agents").list.first?["type"] as? String == "reusable" && call("POST", "projects/OTH/tasks", ["title": "x"], as: "reviewer").status == 201 && call("PATCH", "agents/\(sharedID)", ["body": "new"], as: "reviewer").status == 200, "API lets a reusable agent work where it is assigned")
    let tester = store.agents(in: web.id)[0].id
    check(call("PUT", "projects/OTH/agents/\(tester)").status == 400 && call("PUT", "projects/OTH/agents/x").status == 404 && call("PUT", "projects/x/agents/\(sharedID)").status == 404 && call("GET", place).status == 405 && call("PATCH", "agents/\(sharedID)", ["projects": []]).status == 400
        && call("POST", "projects/OTH/agents", ["name": "Reviewer", "body": ""]).status == 409, "API explains mistakes about reusable agents")
    let sorted = call("PATCH", "agents/\(sharedID)", ["category": " Quality "]), second = call("POST", "agents", ["name": "tester", "body": "t", "category": "quality"])
    func inCategory(_ name: String) -> Int { call("GET", "agents", query: ["category": name]).list.count }
    check(shared.json["category"] is NSNull && made.json["category"] is NSNull && sorted.json["category"] as? String == "Quality" && second.status == 201 && second.json["category"] as? String == "Quality"
        && inCategory("QUALITY") == 2 && inCategory("other") == 0 && call("GET", "agents", query: ["search": "qual"]).list.first?["category"] as? String == "Quality", "API keeps reusable agents in categories")
    let mixed = call("PATCH", "agents/\(sharedID)", ["name": "other", "category": ""])
    check(mixed.status == 400 && store.agent(sharedID)?.name == "reviewer" && call("PATCH", "agents/\(tester)", ["category": "x"]).status == 400 && call("POST", "projects/OTH/agents", ["name": "x", "body": "", "category": "x"]).status == 400
        && call("PATCH", "agents/\(sharedID)", ["category": 5]).status == 400 && call("GET", "projects/OTH/agents", query: ["category": "x"]).status == 400, "API explains mistakes about categories, and saves all of an edit or nothing")
    let cleared = call("PATCH", "agents/\(sharedID)", ["name": "Reviewer", "category": NSNull()])
    check(cleared.json["category"] is NSNull && cleared.json["name"] as? String == "Reviewer" && inCategory("quality") == 1, "API takes an agent out of its category")
    check(call("DELETE", place).status == 204 && call("DELETE", place).status == 204 && call("GET", "projects/OTH/agents").list.isEmpty && call("GET", "agents/\(sharedID)").status == 200, "API unassigns a reusable agent without deleting it")
}
