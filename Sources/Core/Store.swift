import Combine
import Foundation

/// Why a change was refused. Failures of the database itself are thrown as `DatabaseError`.
public enum StoreError: LocalizedError, Equatable {
    case notFound(String)
    case invalid(String)
    case conflict(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let what): "The \(what) no longer exists."
        case .invalid(let message), .conflict(let message): message
        }
    }
}

/// Single source of truth, and the only place that changes data, so the rules here hold for every caller.
/// Every change is saved before it shows in memory; a change that throws leaves both as they were.
@MainActor
public final class Store: ObservableObject {
    @Published public private(set) var projects: [Project] = []
    @Published public private(set) var tasks: [BoardTask] = []
    @Published public private(set) var specs: [Spec] = []
    @Published public private(set) var agents: [Agent] = []
    @Published public private(set) var comments: [Comment] = []

    public let fileURL: URL
    private let records: Records
    private let log: Log
    /// Who the current change belongs to. Everything done in the app itself is the admin's.
    private var actor = Actor.admin
    /// Kept from when the work began, since an agent can rename or delete itself.
    private var actorName = Actor.adminName
    private var lastLoggedEdit: (actor: Actor, entry: String, time: Date)?

    public init(directory: URL, log: Log = .disabled) throws {
        self.log = log
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("specboard.sqlite")
        records = try Records(file: fileURL)
        try reload()
        log.info("Data opened: \(projects.count) projects, \(tasks.count) tasks, \(specs.count) specs, \(agents.count) agents")
    }

    private func reload() throws {
        projects = try records.projects()
        specs = try records.specs()
        agents = try records.agents()
        comments = try records.comments()
        tasks = try records.tasks()
    }

    /// Makes several changes as one: if any of them throws, none is kept.
    public func atomically(_ work: () throws -> Void) throws {
        do { try records.transaction(work) } catch {
            log.info("Grouped changes were undone", error)
            try reload()
            throw error
        }
    }

    /// Makes changes in someone's name: they are logged under it, and it becomes an owner of tasks it moves.
    public func acting<T>(as new: Actor, _ work: () throws -> T) rethrows -> T {
        let previous = (actor, actorName)
        (actor, actorName) = (new, name(of: new))
        defer { (actor, actorName) = previous }
        return try work()
    }

    public func name(of actor: Actor) -> String {
        if case .agent(let id) = actor { agent(id)?.name ?? "?" } else { Actor.adminName }
    }

    public func backup(to url: URL) throws {
        try records.backup(to: url)
        log.info("Data backed up")
    }

    // MARK: Rules shared by all records

    private func index<T: Identifiable>(of id: String, in list: [T], _ what: String) throws -> Int where T.ID == String {
        guard let i = list.firstIndex(where: { $0.id == id }) else { throw StoreError.notFound(what) }
        return i
    }

    private func checkOneLine(_ title: String) throws {
        guard !title.contains(where: \.isNewline) else { throw StoreError.invalid("A name or title must be one line.") }
    }

    private func requiredTitle(_ text: String, _ message: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.invalid(message) }
        try checkOneLine(trimmed)
        return trimmed
    }

    /// The current time in whole milliseconds, always later than the previous change,
    /// so comparing times tells whether a record was edited.
    private func now(after previous: Date? = nil) -> Date {
        func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
        return Date(timeIntervalSince1970: max(ms(Date()), previous.map { ms($0) + 1 } ?? 0) / 1000)
    }

    private func logChange(_ entry: String) {
        let who = if case .agent = actor { "agent \"\(actorName)\"" } else { actorName }
        log.info("\(who): \(entry)")
    }

    /// Text is saved on every keystroke, so repeated edits of the same fields are logged once a minute.
    private func logEdit(_ record: String, _ changes: [(String, Bool)]) {
        let entry = "\(record) edited: \(changes.filter(\.1).map(\.0).joined(separator: ", "))"
        if let last = lastLoggedEdit, (last.actor, last.entry) == (actor, entry), abs(last.time.timeIntervalSinceNow) < 60 { return }
        lastLoggedEdit = (actor, entry, Date())
        logChange(entry)
    }

    // MARK: Projects

    public func project(_ id: String?) -> Project? { projects.first { $0.id == id } }

    /// A free key based on the name, such as WEB, or WEB2 when WEB is taken.
    public func suggestedKey(for name: String) -> String {
        let words = name.uppercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let initials = words.count > 1 ? String(words.prefix(4).compactMap(\.first)) : String(words.first?.prefix(4) ?? "")
        let base = initials.isEmpty ? "PRJ" : initials
        if isKeyAvailable(base) { return base }
        return (2...).lazy.map { "\(base.prefix(6 - String($0).count))\($0)" }.first(where: isKeyAvailable)!
    }

    public func isKeyAvailable(_ key: String) -> Bool { !projects.contains { $0.key == key } }

    @discardableResult
    public func addProject(name: String, key: String) throws -> Project {
        let name = try requiredTitle(name, "A project needs a name.")
        guard !key.isEmpty, key == Project.normalizedKey(key) else {
            throw StoreError.invalid("A project key is 1 to 6 capital English letters or digits, such as WEB.")
        }
        guard isKeyAvailable(key) else { throw StoreError.conflict("The key \(key) is already in use.") }
        let project = Project(id: UUID().uuidString, name: name, key: key, nextNumber: 1)
        try records.insert(project)
        projects.append(project)
        logChange("Project \(key) created")
        return project
    }

    public func renameProject(_ id: String, to name: String) throws {
        let i = try index(of: id, in: projects, "project")
        var project = projects[i]
        project.name = try requiredTitle(name, "A project needs a name.")
        try records.update(project)
        projects[i] = project
        logChange("Project \(project.key) renamed")
    }

    public func deleteProject(_ id: String) throws {
        let key = projects[try index(of: id, in: projects, "project")].key
        try records.deleteProject(id)
        try reload()
        logChange("Project \(key) deleted with its tasks, specs and agents")
    }

    // MARK: Tasks

    public func task(_ id: String?) -> BoardTask? { tasks.first { $0.id == id } }

    public func key(for task: BoardTask) -> String {
        "\(project(task.projectID)?.key ?? "?")-\(task.number)"
    }

    /// The tasks of one column in board order. A search looks in the key, title, description and labels.
    public func column(_ status: Status, in projectID: String, matching search: String = "") -> [BoardTask] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return tasks.filter {
            $0.projectID == projectID && $0.status == status
                && (query.isEmpty || "\(key(for: $0)) \($0.title) \($0.description) \($0.labelText)".localizedCaseInsensitiveContains(query))
        }
        .sorted { ($0.position, $0.number) < ($1.position, $1.number) }
    }

    /// How many tasks of a project still need work.
    public func openTaskCount(in projectID: String) -> Int {
        tasks.filter { $0.projectID == projectID && !$0.status.isClosed }.count
    }

    public func tasks(linkedTo specID: String) -> [BoardTask] {
        tasks.filter { $0.specID == specID }.sorted { $0.number < $1.number }
    }

    private func checkLink(to specID: String?, in projectID: String) throws {
        guard let specID else { return }
        guard let spec = spec(specID) else { throw StoreError.notFound("spec") }
        guard spec.projectID == projectID else { throw StoreError.invalid("A task can only be linked to a spec in its own project.") }
    }

    private func validLabels(_ labels: [String]) throws -> [String] {
        // Labels are typed and saved as one line separated by commas.
        guard !labels.contains(where: { $0.contains(",") || $0.contains(where: \.isNewline) }) else {
            throw StoreError.invalid("A label can't contain a comma or a line break.")
        }
        return labels.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @discardableResult
    public func addTask(projectID: String, title: String, description: String = "", status: Status = .todo, priority: Priority = .medium,
                        type: TaskType = .task, labels: [String] = [], specID: String? = nil) throws -> BoardTask {
        let p = try index(of: projectID, in: projects, "project")
        let title = try requiredTitle(title, "A task needs a title.")
        let labels = try validLabels(labels)
        try checkLink(to: specID, in: projectID)
        var project = projects[p]
        let now = now()
        let task = BoardTask(id: UUID().uuidString, projectID: projectID, number: project.nextNumber, title: title,
                             description: description, status: status, priority: priority, type: type, labels: labels, specID: specID,
                             position: (column(status, in: projectID).last?.position ?? -1) + 1, owners: [], created: now, updated: now)
        project.nextNumber += 1
        try records.transaction {
            try records.update(project)
            try records.insert(task)
            try recordChange(of: task.id, .created, from: nil, to: nil, at: now)
        }
        projects[p] = project
        tasks.append(task)
        logChange("Task \(key(for: task)) created")
        return task
    }

    /// Saves field edits. Status, position and owners are left as they are: `move` changes them.
    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: BoardTask) throws {
        let i = try index(of: changed.id, in: tasks, "task")
        let old = tasks[i]
        var task = changed
        (task.status, task.position, task.owners) = (old.status, old.position, old.owners)
        guard task != old else { return }
        if task.title != old.title { try checkOneLine(task.title) }
        if task.labels != old.labels { task.labels = try validLabels(task.labels) }
        if task.specID != old.specID { try checkLink(to: task.specID, in: task.projectID) }
        task.updated = now(after: task.updated)
        let changes = [
            (TaskChange.Field.title, old.title, task.title), (.description, old.description, task.description),
            (.priority, old.priority.apiName, task.priority.apiName), (.type, old.type.rawValue, task.type.rawValue),
            (.labels, old.labelText, task.labelText),
        ].filter { $0.1 != $0.2 }
        try records.transaction {
            try records.update(task)
            for (field, before, after) in changes { try recordChange(of: task.id, field, from: before, to: after, at: task.updated) }
            if task.specID != old.specID {
                try recordChange(of: task.id, .spec, from: spec(old.specID)?.title, to: spec(task.specID)?.title, at: task.updated)
            }
        }
        tasks[i] = task
        logEdit("Task \(key(for: task))", changes.map { ($0.0.rawValue, true) } + [("spec", old.specID != task.specID)])
    }

    /// Puts the task in a column, before another task there or at the end. Whoever changes its status becomes an owner.
    public func move(_ id: String, to status: Status, before target: String? = nil) throws {
        let moving = tasks[try index(of: id, in: tasks, "task")]
        var order = column(status, in: moving.projectID).map(\.id).filter { $0 != id }
        if let target {
            guard let place = order.firstIndex(of: target) else {
                throw StoreError.invalid("A task can only be placed before another task in the same project and column.")
            }
            order.insert(id, at: place)
        } else {
            order.append(id)
        }
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let newOwner = moving.status != status && !moving.owners.contains(actor)
        var changed = tasks
        for i in changed.indices {
            if let position = positions[changed[i].id] { changed[i].position = position }
            guard changed[i].id == id else { continue }
            (changed[i].status, changed[i].updated) = (status, now(after: moving.updated))
            if newOwner { changed[i].owners.append(actor) }
        }
        try records.transaction {
            for (new, old) in zip(changed, tasks) where new != old { try records.update(new) }
            if newOwner { try records.addOwner(actor, to: id) }
            if moving.status != status { try recordChange(of: id, .status, from: moving.status.rawValue, to: status.rawValue, at: now(after: moving.updated)) }
        }
        tasks = changed
        logChange("Task \(key(for: moving)) \(moving.status == status ? "reordered in" : "moved to") \(status.rawValue)")
    }

    public func deleteTask(_ id: String) throws {
        let i = try index(of: id, in: tasks, "task")
        try records.deleteTask(id)
        let task = tasks.remove(at: i)
        comments.removeAll { $0.taskID == id }
        logChange("Task \(key(for: task)) deleted")
    }

    // MARK: History of tasks

    /// Everything that was changed in a task, oldest first. Read when needed, since it can hold many old texts.
    public func changes(of taskID: String) throws -> [TaskChange] {
        _ = try index(of: taskID, in: tasks, "task")
        return try records.changes(of: taskID)
    }

    private func recordChange(of taskID: String, _ field: TaskChange.Field, from old: String?, to new: String?, at time: Date) throws {
        // Typing in the app is one change, not one for every key. Agents send whole edits, so each of theirs counts.
        if actor == .admin, let last = try records.lastChange(of: taskID), last.author == Actor.adminName, last.field == field, last.isTyped,
           abs(time.timeIntervalSince(last.time)) < TaskChange.typingPause {
            // Typing back what was there before leaves nothing to tell.
            return try last.old == new ? records.deleteChange(last.id) : records.continueChange(last.id, to: new, time: time)
        }
        try records.addChange(of: taskID, field, from: old, to: new, agentID: actor.agentID, author: name(of: actor), time: time)
    }

    // MARK: Comments

    /// The conversation about a task, oldest first.
    public func comments(on taskID: String) -> [Comment] { comments.filter { $0.taskID == taskID } }

    /// Doesn't count as an edit of the task, so it can't get in the way of someone editing it.
    @discardableResult
    public func addComment(to taskID: String, body: String) throws -> Comment {
        let task = tasks[try index(of: taskID, in: tasks, "task")]
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw StoreError.invalid("A comment can't be empty.") }
        let comment = Comment(id: UUID().uuidString, taskID: taskID, author: name(of: actor), body: body,
                              created: now(after: comments.last?.created))    // Later than every other, so the order never changes.
        try records.insert(comment, agentID: actor.agentID)
        comments.append(comment)
        logChange("Comment added to \(key(for: task))")
        return comment
    }

    public func deleteComment(_ id: String) throws {
        let i = try index(of: id, in: comments, "comment")
        try records.deleteComment(id)
        let task = task(comments.remove(at: i).taskID)
        logChange("Comment deleted from \(task.map(key) ?? "?")")
    }

    // MARK: Specs

    public func spec(_ id: String?) -> Spec? { specs.first { $0.id == id } }

    /// The specs of a project, newest first. A search looks in the title and the text.
    public func specs(in projectID: String, matching search: String = "") -> [Spec] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return specs.filter {
            $0.projectID == projectID && (query.isEmpty || "\($0.title) \($0.body)".localizedCaseInsensitiveContains(query))
        }
    }

    @discardableResult
    public func addSpec(projectID: String, title: String = "Untitled spec", body: String = Spec.template,
                        status: SpecStatus = .draft) throws -> Spec {
        _ = try index(of: projectID, in: projects, "project")
        let title = try requiredTitle(title, "A spec needs a title.")
        let now = now()
        let spec = Spec(id: UUID().uuidString, projectID: projectID, title: title, body: body, status: status,
                        created: now, updated: now)
        try records.insert(spec)
        specs.insert(spec, at: 0)
        logChange("Spec \(spec.id) created")
        return spec
    }

    /// Adds all the files or, if anything fails, none of them. Returns the new specs in the given order.
    public func importSpecs(_ files: [SpecImport.File], into projectID: String) throws -> [Spec] {
        let project = projects[try index(of: projectID, in: projects, "project")]
        let now = now()
        // Specs are listed newest first, so later files get slightly earlier times to keep the order.
        let new = files.enumerated().compactMap { n, file in
            file.body.map {
                Spec(id: UUID().uuidString, projectID: projectID, title: file.title, body: $0, status: .draft,
                     created: now.addingTimeInterval(-Double(n) / 1000), updated: now)
            }
        }
        try records.transaction { try new.forEach(records.insert) }
        specs.insert(contentsOf: new, at: 0)
        logChange("\(new.count) specs imported into \(project.key)")
        return new
    }

    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: Spec) throws {
        let i = try index(of: changed.id, in: specs, "spec")
        let old = specs[i]
        guard changed != old else { return }
        if changed.title != old.title { try checkOneLine(changed.title) }
        var spec = changed
        spec.updated = now(after: spec.updated)
        try records.update(spec)
        specs[i] = spec
        logEdit("Spec \(spec.id)", [("title", old.title != spec.title), ("text", old.body != spec.body), ("status", old.status != spec.status)])
    }

    /// Linked tasks are kept and only lose the link.
    public func deleteSpec(_ id: String) throws {
        let title = specs[try index(of: id, in: specs, "spec")].title
        try records.transaction {
            for task in tasks(linkedTo: id) { try recordChange(of: task.id, .spec, from: title, to: nil, at: now()) }
            try records.deleteSpec(id)
        }
        try reload()
        logChange("Spec \(id) deleted")
    }

    // MARK: Agents

    public func agent(_ id: String?) -> Agent? { agents.first { $0.id == id } }

    /// The agents of a project, oldest first. A search looks in the name and the instructions.
    public func agents(in projectID: String, matching search: String = "") -> [Agent] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return agents.filter {
            $0.projectID == projectID && (query.isEmpty || "\($0.name) \($0.body)".localizedCaseInsensitiveContains(query))
        }
    }

    /// Agents are known by name, so a name has to point to one agent in the project, whatever its capital letters.
    public func agent(named name: String, in projectID: String) -> Agent? {
        agents.first { $0.projectID == projectID && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func validAgentName(_ text: String, in projectID: String, except id: String? = nil) throws -> String {
        let name = try requiredTitle(text, "An agent needs a name.")
        guard name.count <= 60 else { throw StoreError.invalid("An agent's name can have up to 60 characters.") }
        guard name.caseInsensitiveCompare(Actor.adminName) != .orderedSame else {
            throw StoreError.invalid("The name \(Actor.adminName) belongs to the person using the app.")
        }
        if let taken = agent(named: name, in: projectID), taken.id != id {
            throw StoreError.conflict("This project already has an agent named \(taken.name).")
        }
        return name
    }

    @discardableResult
    public func addAgent(projectID: String, name: String, body: String = Agent.template) throws -> Agent {
        _ = try index(of: projectID, in: projects, "project")
        let name = try validAgentName(name, in: projectID), now = now()
        let agent = Agent(id: UUID().uuidString, projectID: projectID, name: name, body: body, created: now, updated: now)
        try records.insert(agent)
        agents.append(agent)
        logChange("Agent \"\(name)\" created")
        return agent
    }

    public func update(_ changed: Agent) throws {
        let i = try index(of: changed.id, in: agents, "agent")
        let old = agents[i]
        guard changed != old else { return }
        var agent = changed
        if agent.name != old.name { agent.name = try validAgentName(agent.name, in: agent.projectID, except: agent.id) }
        agent.updated = now(after: agent.updated)
        try records.transaction { try records.update(agent) }
        if agent.name != old.name {
            comments = try records.comments()    // They show the new name.
            logChange("Agent \"\(old.name)\" renamed to \"\(agent.name)\"")
        }
        agents[i] = agent
        if agent.body != old.body { logEdit("Agent \"\(agent.name)\"", [("text", true)]) }
    }

    /// The agent also stops being an owner of tasks.
    public func deleteAgent(_ id: String) throws {
        let name = agents[try index(of: id, in: agents, "agent")].name
        try records.deleteAgent(id)
        try reload()
        logChange("Agent \"\(name)\" deleted")
    }
}
