@testable import Core
import Foundation

/// Changes, order, and what is left after a restart.
@MainActor
func checkStorage(in dir: URL) throws {
    var store: Store! = try Store(directory: dir)
    let p = try store.addProject(name: "My AI Project", key: "AI")
    let spec = try store.addSpec(projectID: p.id, title: "מפרט סוכן")
    let a = try store.addTask(projectID: p.id, title: "a", specIDs: [spec.id])
    let b = try store.addTask(projectID: p.id, title: "b")
    let c = try store.addTask(projectID: p.id, title: "c")
    check(store.key(for: c) == "AI-3", "keys count up")
    try store.move(c.id, to: .todo, before: a.id)
    check(store.column(.todo, in: p.id).map(\.title) == ["c", "a", "b"], "reorder in a column")
    try store.move(a.id, to: .done)
    try store.move(b.id, to: .done, before: a.id)
    var edited = store.task(a.id)!
    edited.description = "שלום \"quotes\" '; DROP TABLE items; -- 🚀"
    edited.labels = ["rag", " ", " eval "]
    try store.update(edited)
    try store.deleteTask(c.id)
    check(try store.addTask(projectID: p.id, title: "d").number == 4, "deleted numbers are not reused")

    store = nil
    store = try Store(directory: dir)
    check(store.column(.done, in: p.id).map(\.title) == ["b", "a"], "status and order survive a restart")
    check(store.task(a.id)?.description == edited.description, "Hebrew, quotes and emoji survive a restart")
    check(store.task(a.id)?.labels == ["rag", "eval"], "labels")
    check(store.task(a.id)?.specIDs == [spec.id], "spec link survives a restart")

    let copy = dir.appendingPathComponent("copy")
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    try store.backup(to: copy.appendingPathComponent("specboard.sqlite"))
    try store.backup(to: copy.appendingPathComponent("specboard.sqlite"))
    check(try Store(directory: copy).tasks.count == store.tasks.count, "backup opens as a full copy")

    try store.renameProject(p.id, to: "שם חדש")
    check(try store.projects[0].name == "שם חדש" && Store(directory: dir).projects == store.projects, "a rename survives a restart")
    let day = store.task(a.id)!.updated
    try store.update(store.task(a.id)!)
    check(store.task(a.id)!.updated == day, "saving without a change doesn't count as an edit")

    try store.deleteSpec(spec.id)
    check(store.task(a.id) != nil && store.task(a.id)?.specIDs == [], "deleting a spec keeps its tasks")
    check(refusal { try store.addProject(name: "dup", key: "AI") } == .conflict("The key AI is already in use."), "duplicate key is reported")
    try store.deleteProject(p.id)
    check(store.tasks.isEmpty && store.projects.isEmpty, "deleting a project deletes its content")
}

/// Rules every caller gets, whether the app or anything else that uses the store.
@MainActor
func checkRules(in dir: URL) throws {
    let folder = dir.appendingPathComponent("rules")
    let store = try Store(directory: folder)
    let web = try store.addProject(name: "  Web site ", key: "WEB"), other = try store.addProject(name: "Other", key: "OTH")
    let spec = try store.addSpec(projectID: web.id, title: "Login", body: "כניסה"), foreign = try store.addSpec(projectID: other.id)
    let task = try store.addTask(projectID: web.id, title: " Fix login ", specIDs: [spec.id])
    check(web.name == "Web site" && task.title == "Fix login", "names are trimmed")

    check(isInvalid(refusal { try store.addProject(name: " ", key: "X") }) && isInvalid(refusal { try store.renameProject(web.id, to: "") })
        && isInvalid(refusal { try store.addTask(projectID: web.id, title: "\n") }) && isInvalid(refusal { try store.addSpec(projectID: web.id, title: " ") }),
        "empty names are refused")
    check(["", "web", "A-B", "TOOLONG", "עבר"].allSatisfy { key in isInvalid(refusal { try store.addProject(name: "x", key: key) }) }, "bad keys are refused")
    var linked = task
    linked.specIDs = [spec.id, foreign.id]
    check(isInvalid(refusal { try store.update(linked) }) && isInvalid(refusal { try store.addTask(projectID: web.id, title: "x", specIDs: [foreign.id]) }),
        "a task can't link to another project's spec")
    try store.deleteSpec(foreign.id)
    check(refusal { try store.move("x", to: .done) } == .notFound("task") && refusal { try store.deleteTask("x") } == .notFound("task")
        && refusal { try store.update(foreign) } == .notFound("spec") && refusal { try store.deleteSpec("x") } == .notFound("spec")
        && refusal { try store.deleteProject("x") } == .notFound("project") && refusal { try store.addSpec(projectID: "x") } == .notFound("project"),
        "missing records are reported")
    check(store.projects.count == 2 && store.tasks.map(\.title) == ["Fix login"] && store.tasks[0].specIDs == [spec.id] && store.specs.map(\.id) == [spec.id], "refused changes leave nothing behind")

    var sneaky = task
    (sneaky.status, sneaky.position, sneaky.labels) = (.done, 9, ["auth"])
    try store.update(sneaky)
    let saved = try Store(directory: folder).task(task.id)
    check(saved?.status == .todo && saved?.position == 0 && saved?.labels == ["auth"] && store.task(task.id)?.status == .todo, "an edit can't change status")

    let second = try store.addTask(projectID: web.id, title: "Second"), elsewhere = try store.addTask(projectID: other.id, title: "Elsewhere")
    let finished = try store.addTask(projectID: web.id, title: "Finished", status: .done)
    check([task.id, elsewhere.id, finished.id, "x"].allSatisfy { target in isInvalid(refusal { try store.move(task.id, to: .todo, before: target) }) }
        && store.column(.todo, in: web.id).map(\.id) == [task.id, second.id], "a task can only be placed before another task in its column")
    for id in [second.id, elsewhere.id, finished.id] { try store.deleteTask(id) }

    var broken = store.task(task.id)!, brokenSpec = store.spec(spec.id)!
    (broken.title, brokenSpec.title) = ("a\nb", "a\nb")
    check(isInvalid(refusal { try store.update(broken) }) && isInvalid(refusal { try store.update(brokenSpec) }) && isInvalid(refusal { try store.renameProject(web.id, to: "a\nb") })
        && isInvalid(refusal { try store.addTask(projectID: web.id, title: "a\nb") }) && isInvalid(refusal { try store.addSpec(projectID: web.id, title: "a\nb") }), "a title is one line")
    broken = store.task(task.id)!
    check(["a,b", "a\nb"].allSatisfy { label in broken.labels = [label]; return isInvalid(refusal { try store.update(broken) }) && isInvalid(refusal { try store.addTask(projectID: web.id, title: "x", labels: [label]) }) }
        && BoardTask.labels(from: " a, ,ב ג,") == ["a", "ב ג"], "a label can't hold a comma or line break")
    let dropped = try store.addTask(projectID: web.id, title: "Dropped", specIDs: [spec.id])
    try store.move(dropped.id, to: .wontDo)
    try store.move(task.id, to: .done)
    let progress = TaskProgress(of: store.tasks(linkedTo: spec.id))
    check(progress.done == 1 && progress.total == 1 && store.openTaskCount(in: web.id) == 0 && TaskProgress(of: [store.task(dropped.id)!]).total == 0, "a task that won't be done isn't open and doesn't hold back progress")
    check(try Store(directory: folder).column(.wontDo, in: web.id).map(\.id) == [dropped.id], "Won't Do survives a restart")
    try store.move(task.id, to: .todo)
    try store.deleteTask(dropped.id)
    check(store.openTaskCount(in: web.id) == 1, "a reopened task counts again")

    broken = store.task(task.id)!
    broken.title = ""
    try store.update(broken)
    check(store.task(task.id)?.title == "", "an empty title is kept while typing")
    broken.title = "Fix login"
    try store.update(broken)

    check(store.suggestedKey(for: "Web") == "WEB2" && store.suggestedKey(for: "אתר") == "PRJ" && store.suggestedKey(for: "Big New Idea") == "BNI", "suggested keys")
    check(["web-1", "LOGIN", "auth", " "].allSatisfy { store.column(.todo, in: web.id, matching: $0).count == 1 }
        && store.column(.todo, in: web.id, matching: "zzz").isEmpty, "task search")
    check(store.specs(in: web.id, matching: "כניסה").map(\.id) == [spec.id] && store.specs(in: other.id).isEmpty, "spec search")
    check(store.tasks(linkedTo: spec.id).map(\.id) == [task.id] && spec.markdown == "# Login\n\nכניסה\n", "linked tasks and Markdown export")
}

/// What happens when the file on disk can't be used. The person must get an error, never a silent loss.
@MainActor
func checkStorageFailures(in dir: URL) throws {
    func folder(_ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func openError(_ url: URL) -> String? {
        do { _ = try Store(directory: url); return nil } catch { return error.localizedDescription }
    }
    let newer = try folder("newer")
    try Database(path: newer.appendingPathComponent("specboard.sqlite").path).run("PRAGMA user_version = 99")
    check(openError(newer) == "This data was created by a newer version of Specboard.", "data from a newer version is not opened")
    let damaged = try folder("damaged"), garbage = Data(repeating: 7, count: 5000)
    try garbage.write(to: damaged.appendingPathComponent("specboard.sqlite"))
    check(try openError(damaged) == "file is not a database" && Data(contentsOf: damaged.appendingPathComponent("specboard.sqlite")) == garbage, "a damaged file is reported and left alone")
    check(openError(try folder("blocked/specboard.sqlite").deletingLastPathComponent()) == "unable to open database file", "a file that can't be opened is reported")

    let broken = try folder("broken"), store = try Store(directory: broken)
    let p = try store.addProject(name: "p", key: "P"), task = try store.addTask(projectID: p.id, title: "a"), spec = try store.addSpec(projectID: p.id)
    let other = try Database(path: store.fileURL.path)
    for table in ["items", "specs"] { try other.run("CREATE TRIGGER no_\(table) BEFORE UPDATE ON \(table) BEGIN SELECT RAISE(ABORT, 'disk trouble'); END") }
    try other.run("CREATE TRIGGER no_new BEFORE INSERT ON items BEGIN SELECT RAISE(ABORT, 'disk trouble'); END")
    func fails(_ work: () throws -> Void) -> Bool { do { try work(); return false } catch { return (error as? DatabaseError)?.message == "disk trouble" } }
    var edited = task, editedSpec = spec
    (edited.title, editedSpec.title) = ("b", "b")
    check(fails { try store.update(edited) } && fails { try store.update(editedSpec) } && fails { try store.move(task.id, to: .done) } && fails { try store.addTask(projectID: p.id, title: "c") }
        && store.tasks == [task] && store.specs == [spec] && store.projects[0].nextNumber == 2, "a change that can't be saved isn't shown")
    let again = try Store(directory: broken)
    check(again.tasks == store.tasks && again.specs == store.specs && again.projects == store.projects, "a change that can't be saved leaves the file as it was")
    check((try? store.backup(to: dir.appendingPathComponent("no/such/folder.sqlite"))) == nil, "a failed backup is reported")
}

/// Words shown on screen and names of files.
@MainActor
func checkModels() {
    check(Status.allCases.map(\.label) == ["Backlog", "To Do", "In Progress", "Done", "Won't Do"] && Priority.allCases.map(\.label) == ["Low", "Medium", "High", "Urgent"]
        && TaskType.allCases.map(\.label) == ["Task", "Feature", "Bug", "Research"] && SpecStatus.allCases.map(\.label) == ["Draft", "Ready", "Implemented"], "labels")
    check(Set(Status.allCases.map(\.id)).count == 5 && Set(Priority.allCases.map(\.id)).count == 4 && Set(TaskType.allCases.map(\.id)).count == 4 && Set(SpecStatus.allCases.map(\.id)).count == 3, "choices are told apart")
    check(Status.allCases.filter(\.isClosed) == [.done, .wontDo] && Status.allCases.map(\.rawValue) == ["backlog", "todo", "in_progress", "done", "wont_do"], "statuses are saved under fixed names")
    let spec = Spec(id: "1", projectID: "p", title: "קלט/פלט", body: "", status: .draft, created: Date(), updated: Date())
    check(spec.fileName == "קלט-פלט.md", "a slash in a title doesn't become a folder")
    check(Project.normalizedKey("ab-ג1 cdefg") == "AB1CDE", "keys are cleaned while typing")
}
