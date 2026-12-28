import Foundation

/// Reads and writes records in SQLite. Knows nothing about the rules; `Store` applies those first.
final class Records {
    private let db: Database
    private static let schemaVersion = 7

    init(file: URL) throws {
        db = try Database(path: file.path)
        try upgrade()
        try db.run("PRAGMA foreign_keys = ON")
    }

    /// Runs before links between tables are enforced, so a table can be replaced without deleting what is linked to it.
    private func upgrade() throws {
        let version = try db.run("PRAGMA user_version").first?["user_version"]?.integer ?? 0
        guard version <= Self.schemaVersion else {
            throw DatabaseError(message: "This data was created by a newer version of Specboard.")
        }
        guard version < Self.schemaVersion else { return }
        try db.run("PRAGMA foreign_keys = OFF")
        try db.transaction {
            if version < 1 { try createFirstTables() }
            if version < 2 { try createAgentTables() }
            if version < 3 { try createCommentTable() }
            if version < 4 { try createHistoryTable() }
            if version < 5 { try addReusableAgents() }
            if version < 6 { try addAgentCategories() }
            if version < 7 { try addTaskSpecs() }
            guard try db.run("PRAGMA foreign_key_check").isEmpty else { throw DatabaseError(message: "The data could not be upgraded, and was left as it was.") }
            try db.run("PRAGMA user_version = \(Self.schemaVersion)")
        }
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

    /// Also deletes the project's tasks, specs and own agents.
    func deleteProject(_ id: String) throws { try db.run("DELETE FROM projects WHERE id=?", [.text(id)]) }

    // MARK: Tasks. Their table is called items, and its columns keep the names they had in the first version.

    func tasks() throws -> [BoardTask] {
        let owners = Dictionary(grouping: try db.run("SELECT * FROM task_owners ORDER BY rowid")) { $0["task_id"]!.string }
        let links = Dictionary(grouping: try db.run("SELECT * FROM task_specs ORDER BY rowid")) { $0["task_id"]!.string }
        return try db.run("SELECT * FROM items ORDER BY position, number").map {
            BoardTask(id: $0["id"]!.string, projectID: $0["project_id"]!.string, number: $0["number"]!.integer,
                      title: $0["title"]!.string, description: $0["body"]!.string,
                      status: Status(rawValue: $0["status"]!.string) ?? .backlog,
                      priority: Priority(rawValue: $0["priority"]!.integer) ?? .medium,
                      type: TaskType(rawValue: $0["kind"]!.string) ?? .task,
                      labels: BoardTask.labels(from: $0["labels"]!.string),
                      specIDs: (links[$0["id"]!.string] ?? []).map { $0["spec_id"]!.string }, position: $0["position"]!.integer,
                      owners: (owners[$0["id"]!.string] ?? []).map { $0["agent_id"]!.optionalString.map(Actor.agent) ?? .admin },
                      created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
    }

    /// The task is added without its owners and specs: `addOwner` and `linkTask` add those.
    func insert(_ task: BoardTask) throws {
        try db.run("""
        INSERT INTO items (id,project_id,number,title,body,status,priority,kind,labels,position,created,updated)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
        """, [.text(task.id), .text(task.projectID), .int(task.number), .text(task.title), .text(task.description), .text(task.status.rawValue),
              .int(task.priority.rawValue), .text(task.type.rawValue), .text(task.labelText),
              .int(task.position), .date(task.created), .date(task.updated)])
    }

    func update(_ task: BoardTask) throws {
        try db.run("UPDATE items SET title=?,body=?,status=?,priority=?,kind=?,labels=?,position=?,updated=? WHERE id=?",
                   [.text(task.title), .text(task.description), .text(task.status.rawValue), .int(task.priority.rawValue),
                    .text(task.type.rawValue), .text(task.labelText), .int(task.position),
                    .date(task.updated), .text(task.id)])
    }

    func deleteTask(_ id: String) throws { try db.run("DELETE FROM items WHERE id=?", [.text(id)]) }

    func addOwner(_ owner: Actor, to taskID: String) throws {
        try db.run("INSERT INTO task_owners (task_id,agent_id) VALUES (?,?)", [.text(taskID), .optional(owner.agentID)])
    }

    /// Replaces the task's links to specs.
    func linkTask(_ id: String, to specIDs: [String]) throws {
        try db.run("DELETE FROM task_specs WHERE task_id=?", [.text(id)])
        for specID in specIDs { try db.run("INSERT INTO task_specs (task_id,spec_id) VALUES (?,?)", [.text(id), .text(specID)]) }
    }

    // MARK: History of tasks

    /// Oldest first.
    func changes(of taskID: String) throws -> [TaskChange] {
        try db.run("SELECT * FROM task_changes WHERE task_id=? ORDER BY id", [.text(taskID)]).compactMap(change)
    }

    func lastChange(of taskID: String) throws -> TaskChange? {
        try db.run("SELECT * FROM task_changes WHERE task_id=? ORDER BY id DESC LIMIT 1", [.text(taskID)]).first.flatMap(change)
    }

    private func change(_ row: [String: SQLValue]) -> TaskChange? {
        TaskChange.Field(rawValue: row["field"]!.string).map {
            TaskChange(id: row["id"]!.integer, taskID: row["task_id"]!.string, author: row["author"]!.string, field: $0,
                       old: row["old"]!.optionalString, new: row["new"]!.optionalString, time: row["time"]!.date)
        }
    }

    func addChange(of taskID: String, _ field: TaskChange.Field, from old: String?, to new: String?, agentID: String?, author: String, time: Date) throws {
        try db.run("INSERT INTO task_changes (task_id,agent_id,author,field,old,new,time) VALUES (?,?,?,?,?,?,?)",
                   [.text(taskID), .optional(agentID), .text(author), .text(field.rawValue), .optional(old), .optional(new), .date(time)])
    }

    func continueChange(_ id: Int, to new: String?, time: Date) throws {
        try db.run("UPDATE task_changes SET new=?,time=? WHERE id=?", [.optional(new), .date(time), .int(id)])
    }

    func deleteChange(_ id: Int) throws { try db.run("DELETE FROM task_changes WHERE id=?", [.int(id)]) }

    // MARK: Comments

    func comments() throws -> [Comment] {
        try db.run("SELECT * FROM comments ORDER BY created, rowid").map {
            Comment(id: $0["id"]!.string, taskID: $0["task_id"]!.string, author: $0["author"]!.string,
                    body: $0["body"]!.string, created: $0["created"]!.date)
        }
    }

    func insert(_ comment: Comment, agentID: String?) throws {
        try db.run("INSERT INTO comments (id,task_id,agent_id,author,body,created) VALUES (?,?,?,?,?,?)",
                   [.text(comment.id), .text(comment.taskID), .optional(agentID), .text(comment.author), .text(comment.body), .date(comment.created)])
    }

    func deleteComment(_ id: String) throws { try db.run("DELETE FROM comments WHERE id=?", [.text(id)]) }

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

    // MARK: Agents

    func agents() throws -> [Agent] {
        let assigned = Dictionary(grouping: try db.run("SELECT * FROM agent_projects ORDER BY rowid")) { $0["agent_id"]!.string }
        return try db.run("SELECT * FROM agents ORDER BY created, rowid").map {
            Agent(id: $0["id"]!.string,
                  scope: $0["project_id"]!.optionalString.map(Agent.Scope.project) ?? .reusable(in: (assigned[$0["id"]!.string] ?? []).map { $0["project_id"]!.string }),
                  category: $0["category"]!.optionalString, name: $0["name"]!.string,
                  body: $0["body"]!.string, created: $0["created"]!.date, updated: $0["updated"]!.date)
        }
    }

    /// A reusable agent is added without its projects: `assignAgent` adds those.
    func insert(_ agent: Agent) throws {
        try db.run("INSERT INTO agents (id,project_id,category,name,body,created,updated) VALUES (?,?,?,?,?,?,?)",
                   [.text(agent.id), .optional(agent.scope.ownProjectID), .optional(agent.category), .text(agent.name), .text(agent.body),
                    .date(agent.created), .date(agent.updated)])
    }

    func update(_ agent: Agent) throws {
        try db.run("UPDATE agents SET name=?,body=?,updated=? WHERE id=?",
                   [.text(agent.name), .text(agent.body), .date(agent.updated), .text(agent.id)])
        for table in ["comments", "task_changes"] {
            try db.run("UPDATE \(table) SET author=? WHERE agent_id=? AND author<>?", [.text(agent.name), .text(agent.id), .text(agent.name)])
        }
    }

    func assignAgent(_ id: String, to projectID: String) throws {
        try db.run("INSERT INTO agent_projects (agent_id,project_id) VALUES (?,?)", [.text(id), .text(projectID)])
    }

    func unassignAgent(_ id: String, from projectID: String) throws {
        try db.run("DELETE FROM agent_projects WHERE agent_id=? AND project_id=?", [.text(id), .text(projectID)])
    }

    func setCategory(_ category: String?, of id: String) throws {
        try db.run("UPDATE agents SET category=? WHERE id=?", [.optional(category), .text(id)])
    }

    func makeAgentReusable(_ id: String) throws { try db.run("UPDATE agents SET project_id=NULL WHERE id=?", [.text(id)]) }

    /// The agent also stops being an owner of tasks.
    func deleteAgent(_ id: String) throws { try db.run("DELETE FROM agents WHERE id=?", [.text(id)]) }

    // MARK: Schema

    private func createFirstTables() throws {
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
    }

    /// Added in the second version.
    private func createAgentTables() throws {
        try db.run("""
        CREATE TABLE agents (id TEXT PRIMARY KEY,
          project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
          name TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
          UNIQUE (project_id, name))
        """)
        // No agent means the admin.
        try db.run("""
        CREATE TABLE task_owners (task_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
          agent_id TEXT REFERENCES agents(id) ON DELETE CASCADE)
        """)
        try db.run("CREATE UNIQUE INDEX one_ownership ON task_owners (task_id, ifnull(agent_id, ''))")
    }

    /// Added in the third version. The author's name is kept as well as the link, so a conversation stays readable after an agent is deleted.
    private func createCommentTable() throws {
        try db.run("""
        CREATE TABLE comments (id TEXT PRIMARY KEY, task_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
          agent_id TEXT REFERENCES agents(id) ON DELETE SET NULL, author TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL)
        """)
    }

    /// Added in the fourth version.
    private func createHistoryTable() throws {
        try db.run("""
        CREATE TABLE task_changes (id INTEGER PRIMARY KEY AUTOINCREMENT, task_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
          agent_id TEXT REFERENCES agents(id) ON DELETE SET NULL, author TEXT NOT NULL, field TEXT NOT NULL, old TEXT, new TEXT, time REAL NOT NULL)
        """)
        try db.run("CREATE INDEX changes_by_task ON task_changes (task_id)")
    }

    /// Added in the fifth version. An agent without a project is reusable. SQLite can't make a column optional, so the table is replaced.
    private func addReusableAgents() throws {
        try db.run("""
        CREATE TABLE new_agents (id TEXT PRIMARY KEY,
          project_id TEXT REFERENCES projects(id) ON DELETE CASCADE,
          name TEXT NOT NULL, body TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL,
          UNIQUE (project_id, name))
        """)
        try db.run("""
        INSERT INTO new_agents (id,project_id,name,body,created,updated)
          SELECT id,project_id,name,body,created,updated FROM agents ORDER BY rowid
        """)
        try db.run("DROP TABLE agents")
        try db.run("ALTER TABLE new_agents RENAME TO agents")
        try db.run("CREATE UNIQUE INDEX one_reusable_name ON agents (name) WHERE project_id IS NULL")
        try db.run("""
        CREATE TABLE agent_projects (agent_id TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
          project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE, UNIQUE (agent_id, project_id))
        """)
    }

    /// Added in the sixth version. Only reusable agents, which have no project, can have a category.
    private func addAgentCategories() throws {
        try db.run("ALTER TABLE agents ADD COLUMN category TEXT CHECK (category IS NULL OR project_id IS NULL)")
    }

    /// Added in the seventh version. Until then a task had one spec at most, in its own row.
    private func addTaskSpecs() throws {
        try db.run("""
        CREATE TABLE task_specs (task_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
          spec_id TEXT NOT NULL REFERENCES specs(id) ON DELETE CASCADE, UNIQUE (task_id, spec_id))
        """)
        try db.run("INSERT INTO task_specs (task_id,spec_id) SELECT id,spec_id FROM items WHERE spec_id IS NOT NULL")
        try db.run("ALTER TABLE items DROP COLUMN spec_id")
    }
}
