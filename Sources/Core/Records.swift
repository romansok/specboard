import Foundation

/// Reads and writes records in SQLite. Knows nothing about the rules; `Store` applies those first.
final class Records {
    private let db: Database
    private static let schemaVersion = 1

    init(file: URL) throws {
        db = try Database(path: file.path)
        try db.run("PRAGMA foreign_keys = ON")
        let version = try db.run("PRAGMA user_version").first?["user_version"]?.integer ?? 0
        guard version <= Self.schemaVersion else {
            throw DatabaseError(message: "This data was created by a newer version of Specboard.")
        }
        if version == 0 { try createSchema() }
    }

    /// Makes several writes as one: if any of them throws, none is kept.
    func transaction(_ work: () throws -> Void) throws { try db.transaction(work) }

    func backup(to url: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: temp) }
        try db.run("VACUUM INTO ?", [.text(temp.path)])
        try Data(contentsOf: temp).write(to: url, options: .atomic)
    }

    // MARK: Projects

    func projects() throws -> [Project] {
        try db.run("SELECT * FROM projects ORDER BY created").map {
            Project(id: $0["id"]!.string, name: $0["name"]!.string, key: $0["key"]!.string,
                    nextNumber: $0["next_number"]!.integer)
        }
    }

    func insert(_ project: Project) throws {
        try db.run("INSERT INTO projects (id,name,key,next_number,created) VALUES (?,?,?,?,?)",
                   [.text(project.id), .text(project.name), .text(project.key), .int(project.nextNumber), .date(Date())])
    }

    func update(_ project: Project) throws {
        try db.run("UPDATE projects SET name=?,next_number=? WHERE id=?", [.text(project.name), .int(project.nextNumber), .text(project.id)])
    }

    /// Also deletes the project's tasks and specs.
    func deleteProject(_ id: String) throws { try db.run("DELETE FROM projects WHERE id=?", [.text(id)]) }

    // MARK: Tasks. Their table is called items, and its columns keep the names they had in the first version.

    func tasks() throws -> [BoardTask] {
        try db.run("SELECT * FROM items ORDER BY position, number").map {
            BoardTask(id: $0["id"]!.string, projectID: $0["project_id"]!.string, number: $0["number"]!.integer,
                      title: $0["title"]!.string, description: $0["body"]!.string,
                      status: Status(rawValue: $0["status"]!.string) ?? .backlog,
                      priority: Priority(rawValue: $0["priority"]!.integer) ?? .medium,
                      type: TaskType(rawValue: $0["kind"]!.string) ?? .task,
                      labels: BoardTask.labels(from: $0["labels"]!.string),
                      specID: $0["spec_id"]!.optionalString, position: $0["position"]!.integer,
                      created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
    }

    func insert(_ task: BoardTask) throws {
        try db.run("""
        INSERT INTO items (id,project_id,number,title,body,status,priority,kind,labels,spec_id,position,created,updated)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [.text(task.id), .text(task.projectID), .int(task.number), .text(task.title), .text(task.description), .text(task.status.rawValue),
              .int(task.priority.rawValue), .text(task.type.rawValue), .text(task.labelText), .optional(task.specID),
              .int(task.position), .date(task.created), .date(task.updated)])
    }

    func update(_ task: BoardTask) throws {
        try db.run("UPDATE items SET title=?,body=?,status=?,priority=?,kind=?,labels=?,spec_id=?,position=?,updated=? WHERE id=?",
                   [.text(task.title), .text(task.description), .text(task.status.rawValue), .int(task.priority.rawValue),
                    .text(task.type.rawValue), .text(task.labelText), .optional(task.specID), .int(task.position),
                    .date(task.updated), .text(task.id)])
    }

    func deleteTask(_ id: String) throws { try db.run("DELETE FROM items WHERE id=?", [.text(id)]) }

    // MARK: Specs

    func specs() throws -> [Spec] {
        try db.run("SELECT * FROM specs ORDER BY created DESC").map {
            Spec(id: $0["id"]!.string, projectID: $0["project_id"]!.string, title: $0["title"]!.string,
                 body: $0["body"]!.string, status: SpecStatus(rawValue: $0["status"]!.string) ?? .draft,
                 created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
    }

    func insert(_ spec: Spec) throws {
        try db.run("INSERT INTO specs (id,project_id,title,body,status,created,updated) VALUES (?,?,?,?,?,?,?)",
                   [.text(spec.id), .text(spec.projectID), .text(spec.title), .text(spec.body), .text(spec.status.rawValue),
                    .date(spec.created), .date(spec.updated)])
    }

    func update(_ spec: Spec) throws {
        try db.run("UPDATE specs SET title=?,body=?,status=?,updated=? WHERE id=?",
                   [.text(spec.title), .text(spec.body), .text(spec.status.rawValue), .date(spec.updated), .text(spec.id)])
    }

    /// Linked tasks are kept and only lose the link.
    func deleteSpec(_ id: String) throws { try db.run("DELETE FROM specs WHERE id=?", [.text(id)]) }

    // MARK: Schema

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
}
