@testable import API
import Core
import Foundation

/// The conversation about a task, in the store, the log and the API.
@MainActor
func checkComments(in dir: URL) throws {
    let folder = dir.appendingPathComponent("comments"), log = Log(directory: folder), store = try Store(directory: folder, log: log)
    let web = try store.addProject(name: "Web", key: "WEB")
    var dev = try store.addAgent(projectID: web.id, name: "dev")
    let task = try store.addTask(projectID: web.id, title: "a"), other = try store.addTask(projectID: web.id, title: "b")
    let first = try store.acting(as: .agent(dev.id)) { try store.addComment(to: task.id, body: "\n secret 🚀 שלום\n\n- [ ] x \n") }
    let second = try store.addComment(to: task.id, body: "answer")
    _ = try store.addComment(to: other.id, body: "elsewhere")
    check(first.author == "dev" && first.body == "secret 🚀 שלום\n\n- [ ] x" && second.author == "admin" && second.created > first.created && store.comments(on: task.id) == [first, second], "comments carry their writer's name, in order")
    check(isInvalid(refusal { try store.addComment(to: task.id, body: " \n ") }) && refusal { try store.addComment(to: "x", body: "a") } == .notFound("task")
        && refusal { try store.deleteComment("x") } == .notFound("comment") && store.comments.count == 3, "comments that can't be saved are refused")
    check(store.task(task.id) == task, "a comment doesn't count as an edit of the task")
    check(try Store(directory: folder).comments == store.comments, "comments survive a restart")
    dev.name = "מפתח"
    try store.update(dev)
    check(try store.comments(on: task.id).map(\.author) == ["מפתח", "admin"] && Store(directory: folder).comments == store.comments, "comments follow an agent's new name")
    try store.deleteAgent(dev.id)
    check(try store.comments(on: task.id).map(\.author) == ["מפתח", "admin"] && Store(directory: folder).comments == store.comments, "comments stay, with their name, after the agent is deleted")
    try store.deleteComment(second.id)
    log.flush()
    let text = try String(contentsOf: log.file!, encoding: .utf8)
    check(["agent \"dev\": Comment added to WEB-1", "admin: Comment added to WEB-1", "admin: Comment deleted from WEB-1"].allSatisfy(text.contains) && !text.contains("secret"), "the log says who commented, without the text")
    try store.deleteTask(task.id)
    check(try store.comments.map(\.body) == ["elsewhere"] && Store(directory: folder).comments == store.comments, "deleting a task deletes its comments")
    try store.deleteProject(web.id)
    check(store.comments.isEmpty, "deleting a project deletes its comments")

    // API
    let router = Router(store: store), shop = try store.addProject(name: "Shop", key: "SHOP")
    _ = try store.addAgent(projectID: shop.id, name: "qa")
    _ = try store.addTask(projectID: shop.id, title: "a")
    func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, as agent: String? = nil) -> Response {
        var headers = ["host": "127.0.0.1"]
        headers["x-specboard-agent"] = agent
        return router.respond(to: Request(method: method, path: ["v1"] + path.split(separator: "/").map(String.init), query: [:], headers: headers,
                                          body: body.map { try! JSONSerialization.data(withJSONObject: $0) } ?? Data()))
    }
    func object(_ response: Response) -> [String: Any] { response.json as? [String: Any] ?? [:] }
    let made = call("POST", "tasks/SHOP-1/comments", ["body": "hello"], as: "qa"), id = object(made)["id"] as? String ?? ""
    _ = call("POST", "tasks/shop-1/comments", ["body": "hi"])
    let listed = call("GET", "tasks/SHOP-1/comments").json as? [[String: Any]] ?? []
    check(made.status == 201 && Set(object(made).keys) == ["id", "taskId", "author", "body", "createdAt"] && listed.map { $0["author"] as? String } == ["qa", "admin"] && listed.map { $0["body"] as? String } == ["hello", "hi"]
        && object(call("GET", "tasks/SHOP-1"))["commentCount"] as? Int == 2 && object(call("GET", "comments/\(id)"))["body"] as? String == "hello", "API adds and reads comments")
    check(call("POST", "tasks/SHOP-1/comments", ["body": ""]).status == 400 && call("POST", "tasks/SHOP-1/comments", [:]).status == 400 && call("POST", "tasks/SHOP-1/comments", ["body": "x", "author": "qa"]).status == 400
        && call("POST", "tasks/SHOP-1/comments", ["body": "x"], as: "ghost").status == 400 && call("GET", "tasks/SHOP-9/comments").status == 404 && call("GET", "comments/x").status == 404
        && call("PATCH", "comments/\(id)", ["body": "x"]).status == 405 && store.comments.count == 2, "API explains mistakes about comments")
    check(call("DELETE", "comments/\(id)", as: "qa").status == 204 && store.comments.map(\.body) == ["hi"], "API deletes comments")
}
