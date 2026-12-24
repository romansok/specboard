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

    public let fileURL: URL
    private let records: Records
    private let log: Log
    private var lastLoggedEdit: (entry: String, time: Date)?

    public init(directory: URL, log: Log = .disabled) throws {
        self.log = log
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("specboard.sqlite")
        records = try Records(file: fileURL)
        try reload()
        log.info("Data opened: \(projects.count) projects, \(tasks.count) tasks, \(specs.count) specs")
    }

    private func reload() throws {
        projects = try records.projects()
        specs = try records.specs()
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

    /// Text is saved on every keystroke, so repeated edits of the same fields are logged once a minute.
    private func logEdit(_ record: String, _ changes: [(String, Bool)]) {
        let entry = "\(record) edited: \(changes.filter(\.1).map(\.0).joined(separator: ", "))"
        if let last = lastLoggedEdit, last.entry == entry, abs(last.time.timeIntervalSinceNow) < 60 { return }
        lastLoggedEdit = (entry, Date())
        log.info(entry)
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
        log.info("Project \(key) created")
        return project
    }

    public func renameProject(_ id: String, to name: String) throws {
        let i = try index(of: id, in: projects, "project")
        var project = projects[i]
        project.name = try requiredTitle(name, "A project needs a name.")
        try records.update(project)
        projects[i] = project
        log.info("Project \(project.key) renamed")
    }

    public func deleteProject(_ id: String) throws {
        let key = projects[try index(of: id, in: projects, "project")].key
        try records.deleteProject(id)
        try reload()
        log.info("Project \(key) deleted with its tasks and specs")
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
                             position: (column(status, in: projectID).last?.position ?? -1) + 1, created: now, updated: now)
        project.nextNumber += 1
        try records.transaction {
            try records.update(project)
            try records.insert(task)
        }
        projects[p] = project
        tasks.append(task)
        log.info("Task \(key(for: task)) created")
        return task
    }

    /// Saves field edits. Status and position are left as they are: `move` changes them, so ordering stays right.
    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: BoardTask) throws {
        let i = try index(of: changed.id, in: tasks, "task")
        let old = tasks[i]
        var task = changed
        (task.status, task.position) = (old.status, old.position)
        guard task != old else { return }
        if task.title != old.title { try checkOneLine(task.title) }
        if task.labels != old.labels { task.labels = try validLabels(task.labels) }
        if task.specID != old.specID { try checkLink(to: task.specID, in: task.projectID) }
        task.updated = now(after: task.updated)
        try records.update(task)
        tasks[i] = task
        logEdit("Task \(key(for: task))", [("title", old.title != task.title), ("description", old.description != task.description),
                                          ("priority", old.priority != task.priority), ("type", old.type != task.type),
                                          ("labels", old.labels != task.labels), ("spec", old.specID != task.specID)])
    }

    /// Puts the task in a column, before another task there or at the end.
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
        var changed = tasks
        for i in changed.indices {
            if let position = positions[changed[i].id] { changed[i].position = position }
            if changed[i].id == id { (changed[i].status, changed[i].updated) = (status, now(after: moving.updated)) }
        }
        try records.transaction {
            for (new, old) in zip(changed, tasks) where new != old { try records.update(new) }
        }
        tasks = changed
        log.info("Task \(key(for: moving)) \(moving.status == status ? "reordered in" : "moved to") \(status.rawValue)")
    }

    public func deleteTask(_ id: String) throws {
        let i = try index(of: id, in: tasks, "task")
        try records.deleteTask(id)
        let task = tasks.remove(at: i)
        log.info("Task \(key(for: task)) deleted")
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
        log.info("Spec \(spec.id) created")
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
        log.info("\(new.count) specs imported into \(project.key)")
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
        _ = try index(of: id, in: specs, "spec")
        try records.deleteSpec(id)
        try reload()
        log.info("Spec \(id) deleted")
    }
}
