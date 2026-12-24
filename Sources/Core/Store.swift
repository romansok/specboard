import Foundation
import Combine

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
/// Every change is written to SQLite before it shows in memory; a change that throws leaves both as they were.
@MainActor
public final class Store: ObservableObject {
    @Published public private(set) var projects: [Project] = []
    @Published public private(set) var items: [Item] = []
    @Published public private(set) var specs: [Spec] = []

    public let fileURL: URL
    private let db: Database
    private let log: Log
    private var lastLoggedEdit: (entry: String, time: Date)?
    private static let schemaVersion = 1

    public init(directory: URL, log: Log = .disabled) throws {
        self.log = log
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("specboard.sqlite")
        db = try Database(path: fileURL.path)
        try db.run("PRAGMA foreign_keys = ON")
        let version = try db.run("PRAGMA user_version").first?["user_version"]?.integer ?? 0
        guard version <= Self.schemaVersion else {
            throw DatabaseError(message: "This data was created by a newer version of Specboard.")
        }
        if version == 0 { try createSchema() }
        try reload()
        log.info("Data opened: \(projects.count) projects, \(items.count) tasks, \(specs.count) specs")
    }

    private func createSchema() throws {
        try db.transaction {
            try db.run("""
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL, key TEXT NOT NULL UNIQUE,
              next_number INTEGER NOT NULL, created REAL NOT NULL)
            """)
            try db.run("""
            CREATE TABLE specs (id TEXT PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
              title TEXT NOT NULL, body TEXT NOT NULL, status TEXT NOT NULL,
              created REAL NOT NULL, updated REAL NOT NULL)
            """)
            try db.run("""
            CREATE TABLE items (id TEXT PRIMARY KEY,
              project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
              number INTEGER NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, status TEXT NOT NULL,
              priority INTEGER NOT NULL, kind TEXT NOT NULL, labels TEXT NOT NULL,
              spec_id TEXT REFERENCES specs(id) ON DELETE SET NULL,
              position INTEGER NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
              UNIQUE (project_id, number))
            """)
            try db.run("PRAGMA user_version = \(Self.schemaVersion)")
        }
    }

    private func reload() throws {
        projects = try db.run("SELECT * FROM projects ORDER BY created").map {
            Project(id: $0["id"]!.string, name: $0["name"]!.string, key: $0["key"]!.string,
                    nextNumber: $0["next_number"]!.integer)
        }
        specs = try db.run("SELECT * FROM specs ORDER BY created DESC").map {
            Spec(id: $0["id"]!.string, projectID: $0["project_id"]!.string, title: $0["title"]!.string,
                 body: $0["body"]!.string, status: SpecStatus(rawValue: $0["status"]!.string) ?? .draft,
                 created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
        items = try db.run("SELECT * FROM items ORDER BY position, number").map {
            Item(id: $0["id"]!.string, projectID: $0["project_id"]!.string, number: $0["number"]!.integer,
                 title: $0["title"]!.string, body: $0["body"]!.string,
                 status: Status(rawValue: $0["status"]!.string) ?? .backlog,
                 priority: Priority(rawValue: $0["priority"]!.integer) ?? .medium,
                 kind: Kind(rawValue: $0["kind"]!.string) ?? .task, labels: $0["labels"]!.string,
                 specID: $0["spec_id"]!.optionalString, position: $0["position"]!.integer,
                 created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
    }

    private func index<T: Identifiable>(of id: String, in list: [T], _ what: String) throws -> Int where T.ID == String {
        guard let i = list.firstIndex(where: { $0.id == id }) else { throw StoreError.notFound(what) }
        return i
    }

    private func required(_ text: String, _ message: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.invalid(message) }
        return trimmed
    }

    /// Makes several changes as one: if any of them throws, none is kept.
    public func atomically(_ work: () throws -> Void) throws {
        do { try db.transaction(work) } catch {
            log.error("Grouped changes were undone", error)
            try reload()
            throw error
        }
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
        let name = try required(name, "A project needs a name.")
        guard !key.isEmpty, key == Project.normalizedKey(key) else {
            throw StoreError.invalid("A project key is 1 to 6 capital English letters or digits, such as WEB.")
        }
        guard isKeyAvailable(key) else { throw StoreError.conflict("The key \(key) is already in use.") }
        let project = Project(id: UUID().uuidString, name: name, key: key, nextNumber: 1)
        try db.run("INSERT INTO projects VALUES (?,?,?,?,?)",
                   [.text(project.id), .text(name), .text(key), .int(1), .real(Date().timeIntervalSince1970)])
        projects.append(project)
        log.info("Project \(key) created")
        return project
    }

    public func renameProject(_ id: String, to name: String) throws {
        let i = try index(of: id, in: projects, "project")
        let name = try required(name, "A project needs a name.")
        try db.run("UPDATE projects SET name=? WHERE id=?", [.text(name), .text(id)])
        projects[i].name = name
        log.info("Project \(projects[i].key) renamed")
    }

    public func deleteProject(_ id: String) throws {
        let key = projects[try index(of: id, in: projects, "project")].key
        try db.run("DELETE FROM projects WHERE id=?", [.text(id)])
        try reload()
        log.info("Project \(key) deleted with its tasks and specs")
    }

    // MARK: Items

    public func item(_ id: String?) -> Item? { items.first { $0.id == id } }
    public func key(for item: Item) -> String {
        "\(project(item.projectID)?.key ?? "?")-\(item.number)"
    }
    /// The tasks of one column in board order. A search looks in the key, title, description and labels.
    public func column(_ status: Status, in projectID: String, matching search: String = "") -> [Item] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return items.filter {
            $0.projectID == projectID && $0.status == status
                && (query.isEmpty || "\(key(for: $0)) \($0.title) \($0.body) \($0.labels)".localizedCaseInsensitiveContains(query))
        }
        .sorted { ($0.position, $0.number) < ($1.position, $1.number) }
    }
    public func items(linkedTo specID: String) -> [Item] {
        items.filter { $0.specID == specID }.sorted { $0.number < $1.number }
    }

    private func checkLink(to specID: String?, in projectID: String) throws {
        guard let specID else { return }
        guard let spec = spec(specID) else { throw StoreError.notFound("spec") }
        guard spec.projectID == projectID else { throw StoreError.invalid("A task can only be linked to a spec in its own project.") }
    }

    @discardableResult
    public func addItem(projectID: String, title: String, body: String = "", status: Status = .todo, priority: Priority = .medium,
                        kind: Kind = .task, labels: String = "", specID: String? = nil) throws -> Item {
        let p = try index(of: projectID, in: projects, "project")
        let title = try required(title, "A task needs a title.")
        try checkLink(to: specID, in: projectID)
        let now = now()
        let position = (column(status, in: projectID).last?.position ?? -1) + 1
        let item = Item(id: UUID().uuidString, projectID: projectID, number: projects[p].nextNumber, title: title,
                        body: body, status: status, priority: priority, kind: kind, labels: labels, specID: specID,
                        position: position, created: now, updated: now)
        try db.transaction {
            try db.run("UPDATE projects SET next_number = next_number + 1 WHERE id=?", [.text(projectID)])
            try db.run("""
            INSERT INTO items (id,project_id,number,title,body,status,priority,kind,labels,spec_id,position,created,updated)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(item.id), .text(projectID), .int(item.number), .text(title), .text(body), .text(status.rawValue),
                  .int(priority.rawValue), .text(kind.rawValue), .text(labels), specID.map { .text($0) } ?? .null,
                  .int(position), .real(now.timeIntervalSince1970), .real(now.timeIntervalSince1970)])
        }
        projects[p].nextNumber += 1
        items.append(item)
        log.info("Task \(key(for: item)) created")
        return item
    }

    /// Saves field edits. Status and position are left as they are: `move` changes them, so ordering stays right.
    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: Item) throws {
        let i = try index(of: changed.id, in: items, "task")
        var item = changed
        (item.status, item.position) = (items[i].status, items[i].position)
        guard item != items[i] else { return }
        if item.specID != items[i].specID { try checkLink(to: item.specID, in: item.projectID) }
        item.updated = now(after: item.updated)
        try db.run("UPDATE items SET title=?,body=?,priority=?,kind=?,labels=?,spec_id=?,updated=? WHERE id=?",
                   [.text(item.title), .text(item.body), .int(item.priority.rawValue), .text(item.kind.rawValue),
                    .text(item.labels), item.specID.map { .text($0) } ?? .null,
                    .real(item.updated.timeIntervalSince1970), .text(item.id)])
        let old = items[i]
        items[i] = item
        logEdit("Task \(key(for: item))", [("title", old.title != item.title), ("description", old.body != item.body),
                                          ("priority", old.priority != item.priority), ("type", old.kind != item.kind),
                                          ("labels", old.labels != item.labels), ("spec", old.specID != item.specID)])
    }

    /// Puts the item in a column, before another item or at the end.
    public func move(_ id: String, to status: Status, before target: String? = nil) throws {
        let moving = items[try index(of: id, in: items, "task")]
        guard target != id else { return }
        var order = column(status, in: moving.projectID).map(\.id).filter { $0 != id }
        order.insert(id, at: target.flatMap { order.firstIndex(of: $0) } ?? order.count)
        let now = now(after: moving.updated)
        try db.transaction {
            try db.run("UPDATE items SET status=?, updated=? WHERE id=?",
                       [.text(status.rawValue), .real(now.timeIntervalSince1970), .text(id)])
            for (n, itemID) in order.enumerated() {
                try db.run("UPDATE items SET position=? WHERE id=?", [.int(n), .text(itemID)])
            }
        }
        var copy = items
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for i in copy.indices {
            if let n = positions[copy[i].id] { copy[i].position = n }
            if copy[i].id == id { copy[i].status = status; copy[i].updated = now }
        }
        items = copy
        log.info("Task \(key(for: moving)) \(moving.status == status ? "reordered in" : "moved to") \(status.rawValue)")
    }

    public func deleteItem(_ id: String) throws {
        let i = try index(of: id, in: items, "task")
        try db.run("DELETE FROM items WHERE id=?", [.text(id)])
        let item = items.remove(at: i)
        log.info("Task \(key(for: item)) deleted")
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
        let title = try required(title, "A spec needs a title.")
        let now = now()
        let spec = Spec(id: UUID().uuidString, projectID: projectID, title: title, body: body, status: status,
                        created: now, updated: now)
        try insert(spec)
        specs.insert(spec, at: 0)
        log.info("Spec \(spec.id) created")
        return spec
    }

    /// Adds all the files or, if anything fails, none of them. Returns the new specs in the given order.
    public func importSpecs(_ files: [SpecImport.File], into projectID: String) throws -> [Spec] {
        _ = try index(of: projectID, in: projects, "project")
        let now = now()
        // Specs are listed newest first, so later files get slightly earlier times to keep the order.
        let new = files.enumerated().compactMap { n, file in
            file.body.map {
                Spec(id: UUID().uuidString, projectID: projectID, title: file.title, body: $0, status: .draft,
                     created: now.addingTimeInterval(-Double(n) / 1000), updated: now)
            }
        }
        try db.transaction { try new.forEach(insert) }
        specs.insert(contentsOf: new, at: 0)
        log.info("\(new.count) specs imported into \(project(projectID)?.key ?? "?")")
        return new
    }

    private func insert(_ spec: Spec) throws {
        try db.run("INSERT INTO specs (id,project_id,title,body,status,created,updated) VALUES (?,?,?,?,?,?,?)",
                   [.text(spec.id), .text(spec.projectID), .text(spec.title), .text(spec.body), .text(spec.status.rawValue),
                    .real(spec.created.timeIntervalSince1970), .real(spec.updated.timeIntervalSince1970)])
    }

    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: Spec) throws {
        let i = try index(of: changed.id, in: specs, "spec")
        guard specs[i] != changed else { return }
        var spec = changed
        spec.updated = now(after: spec.updated)
        try db.run("UPDATE specs SET title=?,body=?,status=?,updated=? WHERE id=?",
                   [.text(spec.title), .text(spec.body), .text(spec.status.rawValue),
                    .real(spec.updated.timeIntervalSince1970), .text(spec.id)])
        let old = specs[i]
        specs[i] = spec
        logEdit("Spec \(spec.id)", [("title", old.title != spec.title), ("text", old.body != spec.body), ("status", old.status != spec.status)])
    }

    /// Linked tasks are kept and only lose the link.
    public func deleteSpec(_ id: String) throws {
        _ = try index(of: id, in: specs, "spec")
        try db.run("DELETE FROM specs WHERE id=?", [.text(id)])
        try reload()
        log.info("Spec \(id) deleted")
    }

    // MARK: Backup

    public func backup(to url: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: temp) }
        try db.run("VACUUM INTO ?", [.text(temp.path)])
        try Data(contentsOf: temp).write(to: url, options: .atomic)
        log.info("Data backed up")
    }
}
