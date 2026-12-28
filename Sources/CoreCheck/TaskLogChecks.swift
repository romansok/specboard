@testable import API
@testable import Core
import Foundation
@testable import Interface

/// The history of a task.
@MainActor
func checkTaskLog(in dir: URL) throws {
    let folder = dir.appendingPathComponent("history"), store = try Store(directory: folder)
    let web = try store.addProject(name: "Web", key: "WEB"), spec = try store.addSpec(projectID: web.id, title: "כניסה")
    var dev = try store.addAgent(projectID: web.id, name: "dev")
    let id = try store.addTask(projectID: web.id, title: "a").id
    /// Entries as "author field: from > to".
    func history(_ store: Store) throws -> [String] {
        try store.changes(of: id).map { "\($0.author) \($0.field.rawValue): \($0.old ?? "-") > \($0.new ?? "-")" }
    }
    func edit(as actor: Actor = .admin, _ change: (inout BoardTask) -> Void) throws {
        var task = store.task(id)!
        change(&task)
        try store.acting(as: actor) { try store.update(task) }
    }
    check(try history(store) == ["admin created: - > -"] && refusal { try store.changes(of: "x") } == .notFound("task"), "a task's log starts when it is created")

    for text in ["ab", "abc", "abcd"] { try edit { $0.title = text } }
    try edit { $0.description = "ש" }
    try edit { $0.description = "שלום" }
    try edit { $0.title = "new" }
    check(try history(store).dropFirst() == ["admin title: a > abcd", "admin description:  > שלום", "admin title: abcd > new"], "typing is one change in a task's log")
    try edit { $0.title = "ne" }
    try edit { $0.title = "abcd" }
    check(try history(store).count == 3, "typing back the old text leaves nothing in a task's log")

    let agent = Actor.agent(dev.id)
    try edit(as: agent) { ($0.title, $0.description) = ("one", "1") }
    try edit(as: agent) { $0.title = "two" }
    try edit(as: agent) { $0.title = "three" }
    try edit(as: agent) { ($0.priority, $0.type, $0.labels, $0.specIDs) = (.urgent, .bug, ["ui", "x"], [spec.id]) }
    try store.acting(as: agent) { try store.move(id, to: .inProgress) }
    try store.move(id, to: .inProgress)
    try store.move(id, to: .done)
    let agentEdits = ["dev title: abcd > one", "dev description: שלום > 1", "dev title: one > two", "dev title: two > three",
                      "dev priority: medium > urgent", "dev type: task > bug", "dev labels:  > ui, x", "dev spec: - > כניסה", "dev status: todo > in_progress", "admin status: in_progress > done"]
    check(try history(store).dropFirst(3) == agentEdits[...], "every edit of an agent, and every status, is in a task's log")
    let times = try store.changes(of: id).map(\.time)
    check(times == times.sorted(), "a task's log is in order")

    let count = try history(store).count
    _ = refusal { try store.atomically { try store.move(id, to: .todo); try edit { $0.priority = .low }; throw StoreError.notFound("x") } }
    _ = refusal { try edit { $0.title = "a\nb" } }
    try store.addComment(to: id, body: "x")
    check(try history(store).count == count, "refused and undone changes aren't in a task's log")
    dev.name = "מפתח"
    try store.update(dev)
    try store.deleteAgent(dev.id)
    try store.deleteSpec(spec.id)
    let reopened = try Store(directory: folder)
    check(try history(reopened) == history(store) && history(store).contains("מפתח spec: - > כניסה") && history(store).last == "admin spec: כניסה > -", "a task's log keeps names of deleted agents and specs, and survives a restart")

    // On screen
    let shown = try store.changes(of: id).map { [$0.shown($0.old), $0.shown($0.new)] }
    check(shown.contains(["To Do", "In Progress"]) && shown.contains(["Medium", "Urgent"]) && shown.contains(["Task", "Bug"]) && shown.contains(["None", "ui, x"]) && shown.contains(["Empty", "שלום"]) && shown.last == ["כניסה", "None"], "a task's log uses the names on screen")

    // API
    let router = Router(store: store)
    func get(_ path: [String], _ method: String = "GET") -> Response { router.respond(to: Request(method: method, path: ["v1"] + path, query: [:], headers: ["host": "127.0.0.1"], body: Data())) }
    let json = get(["tasks", "WEB-1", "changes"]).json as? [[String: Any]] ?? []
    check(json.count == (try history(store).count) && json[0]["field"] as? String == "created" && json[0]["from"] is NSNull && json[8]["field"] as? String == "type" && json[8]["to"] as? String == "bug"
        && Set(json[0].keys) == ["author", "field", "from", "to", "changedAt"] && get(["tasks", "WEB-9", "changes"]).status == 404 && get(["tasks", "WEB-1", "changes"], "POST").status == 405, "API reads a task's log")

    let one = try store.addSpec(projectID: web.id, title: "One"), two = try store.addSpec(projectID: web.id, title: "Two")
    let start = try history(store).count
    try edit { $0.specIDs = [one.id, two.id, one.id] }
    check(store.task(id)?.specIDs == [one.id, two.id] && store.tasks(linkedTo: two.id).map(\.id) == [id], "a task can be linked to several specs, once to each")
    try edit { $0.specIDs = [two.id] }
    check(try history(store).dropFirst(start) == ["admin spec: - > One", "admin spec: - > Two", "admin spec: One > -"] && Store(directory: folder).task(id)?.specIDs == [two.id], "each spec that is linked or unlinked is in a task's log")

    try store.deleteTask(id)
    let db = try Database(path: folder.appendingPathComponent("specboard.sqlite").path)
    check(try db.run("SELECT * FROM task_changes").isEmpty, "deleting a task deletes its log")
}
