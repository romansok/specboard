import Foundation
import Combine

/// Single source of truth. Every change is written to SQLite before it shows in memory.
@MainActor
public final class Store: ObservableObject {
    @Published public private(set) var projects: [Project] = []
    @Published public private(set) var items: [Item] = []
    @Published public private(set) var specs: [Spec] = []
    @Published public var errorMessage: String?

    public let fileURL: URL
    private let db: Database
    private static let schemaVersion = 1

    public init(directory: URL) throws {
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

    /// Runs a write; a failure is shown to the user instead of being swallowed.
    private func attempt(_ work: () throws -> Void) -> Bool {
        do { try work(); return true } catch {
            errorMessage = "Your last change was not saved: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Projects

    public static func suggestedKey(for name: String) -> String {
        let words = name.uppercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let key = words.count > 1 ? String(words.prefix(4).compactMap(\.first)) : String(words.first?.prefix(4) ?? "")
        return key.isEmpty ? "PRJ" : key
    }

    public func isKeyAvailable(_ key: String) -> Bool { !projects.contains { $0.key == key } }

    @discardableResult
    public func addProject(name: String, key: String) -> Project? {
        let project = Project(id: UUID().uuidString, name: name, key: key, nextNumber: 1)
        guard attempt({
            try db.run("INSERT INTO projects VALUES (?,?,?,?,?)",
                       [.text(project.id), .text(name), .text(key), .int(1), .real(Date().timeIntervalSince1970)])
        }) else { return nil }
        projects.append(project)
        return project
    }

    public func renameProject(_ id: String, to name: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }),
              attempt({ try db.run("UPDATE projects SET name=? WHERE id=?", [.text(name), .text(id)]) }) else { return }
        projects[i].name = name
    }

    public func deleteProject(_ id: String) {
        _ = attempt { try db.run("DELETE FROM projects WHERE id=?", [.text(id)]); try reload() }
    }

    // MARK: Items

    public func item(_ id: String?) -> Item? { items.first { $0.id == id } }
    public func key(for item: Item) -> String {
        "\(projects.first { $0.id == item.projectID }?.key ?? "?")-\(item.number)"
    }
    public func column(_ status: Status, in projectID: String) -> [Item] {
        items.filter { $0.projectID == projectID && $0.status == status }.sorted { ($0.position, $0.number) < ($1.position, $1.number) }
    }

    @discardableResult
    public func addItem(projectID: String, title: String, status: Status = .todo, priority: Priority = .medium,
                        kind: Kind = .task, specID: String? = nil) -> Item? {
        guard let p = projects.firstIndex(where: { $0.id == projectID }) else { return nil }
        let now = Date()
        let position = (column(status, in: projectID).last?.position ?? -1) + 1
        let item = Item(id: UUID().uuidString, projectID: projectID, number: projects[p].nextNumber, title: title,
                        body: "", status: status, priority: priority, kind: kind, labels: "", specID: specID,
                        position: position, created: now, updated: now)
        guard attempt({
            try db.transaction {
                try db.run("UPDATE projects SET next_number = next_number + 1 WHERE id=?", [.text(projectID)])
                try db.run("""
                INSERT INTO items (id,project_id,number,title,body,status,priority,kind,labels,spec_id,position,created,updated)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [.text(item.id), .text(projectID), .int(item.number), .text(title), .text(""), .text(status.rawValue),
                      .int(priority.rawValue), .text(kind.rawValue), .text(""), specID.map { .text($0) } ?? .null,
                      .int(position), .real(now.timeIntervalSince1970), .real(now.timeIntervalSince1970)])
            }
        }) else { return nil }
        projects[p].nextNumber += 1
        items.append(item)
        return item
    }

    /// Saves field edits. Use `move` to change status, so ordering stays right.
    public func update(_ changed: Item) {
        guard let i = items.firstIndex(where: { $0.id == changed.id }), items[i] != changed else { return }
        var item = changed
        item.updated = Date()
        guard attempt({
            try db.run("UPDATE items SET title=?,body=?,priority=?,kind=?,labels=?,spec_id=?,updated=? WHERE id=?",
                       [.text(item.title), .text(item.body), .int(item.priority.rawValue), .text(item.kind.rawValue),
                        .text(item.labels), item.specID.map { .text($0) } ?? .null,
                        .real(item.updated.timeIntervalSince1970), .text(item.id)])
        }) else { return }
        items[i] = item
    }

    /// Puts the item in a column, before another item or at the end.
    public func move(_ id: String, to status: Status, before target: String? = nil) {
        guard let moving = item(id), target != id else { return }
        var order = column(status, in: moving.projectID).map(\.id).filter { $0 != id }
        order.insert(id, at: target.flatMap { order.firstIndex(of: $0) } ?? order.count)
        let now = Date()
        guard attempt({
            try db.transaction {
                try db.run("UPDATE items SET status=?, updated=? WHERE id=?",
                           [.text(status.rawValue), .real(now.timeIntervalSince1970), .text(id)])
                for (n, itemID) in order.enumerated() {
                    try db.run("UPDATE items SET position=? WHERE id=?", [.int(n), .text(itemID)])
                }
            }
        }) else { return }
        var copy = items
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for i in copy.indices {
            if let n = positions[copy[i].id] { copy[i].position = n }
            if copy[i].id == id { copy[i].status = status; copy[i].updated = now }
        }
        items = copy
    }

    public func deleteItem(_ id: String) {
        guard attempt({ try db.run("DELETE FROM items WHERE id=?", [.text(id)]) }) else { return }
        items.removeAll { $0.id == id }
    }

    // MARK: Specs

    public func spec(_ id: String?) -> Spec? { specs.first { $0.id == id } }

    @discardableResult
    public func addSpec(projectID: String, title: String = "Untitled spec", body: String = Spec.template) -> Spec? {
        let now = Date()
        let spec = Spec(id: UUID().uuidString, projectID: projectID, title: title, body: body, status: .draft,
                        created: now, updated: now)
        guard attempt({ try insert(spec) }) else { return nil }
        specs.insert(spec, at: 0)
        return spec
    }

    /// Adds all the files or, if anything fails, none of them. Returns the new specs in the given order.
    public func importSpecs(_ files: [SpecImport.File], into projectID: String) -> [Spec] {
        let now = Date()
        // Specs are listed newest first, so later files get slightly earlier times to keep the order.
        let new = files.enumerated().compactMap { n, file in
            file.body.map {
                Spec(id: UUID().uuidString, projectID: projectID, title: file.title, body: $0, status: .draft,
                     created: now.addingTimeInterval(-Double(n) / 1000), updated: now)
            }
        }
        guard attempt({ try db.transaction { try new.forEach(insert) } }) else { return [] }
        specs.insert(contentsOf: new, at: 0)
        return new
    }

    private func insert(_ spec: Spec) throws {
        try db.run("INSERT INTO specs (id,project_id,title,body,status,created,updated) VALUES (?,?,?,?,?,?,?)",
                   [.text(spec.id), .text(spec.projectID), .text(spec.title), .text(spec.body), .text(spec.status.rawValue),
                    .real(spec.created.timeIntervalSince1970), .real(spec.updated.timeIntervalSince1970)])
    }

    public func update(_ changed: Spec) {
        guard let i = specs.firstIndex(where: { $0.id == changed.id }), specs[i] != changed else { return }
        var spec = changed
        spec.updated = Date()
        guard attempt({
            try db.run("UPDATE specs SET title=?,body=?,status=?,updated=? WHERE id=?",
                       [.text(spec.title), .text(spec.body), .text(spec.status.rawValue),
                        .real(spec.updated.timeIntervalSince1970), .text(spec.id)])
        }) else { return }
        specs[i] = spec
    }

    /// Linked tasks are kept and only lose the link.
    public func deleteSpec(_ id: String) {
        _ = attempt { try db.run("DELETE FROM specs WHERE id=?", [.text(id)]); try reload() }
    }

    // MARK: Backup

    public func backup(to url: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: temp) }
        try db.run("VACUUM INTO ?", [.text(temp.path)])
        try Data(contentsOf: temp).write(to: url, options: .atomic)
    }
}
