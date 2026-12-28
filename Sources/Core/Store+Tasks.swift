import Foundation

/// Tasks, with their history and comments.
extension Store {
    public func task(_ id: String?) -> BoardTask? { tasks.first { $0.id == id } }

    public func key(for task: BoardTask) -> String {
        "\(project(task.projectID)?.key ?? "?")-\(task.number)"
    }

    /// The tasks of one column in board order. A search looks in the key, title, description and labels.
    public func column(_ status: Status, in projectID: String, matching search: String = "") -> [BoardTask] {
        tasks.filter {
            $0.projectID == projectID && $0.status == status
                && "\(key(for: $0)) \($0.title) \($0.description) \($0.labelText)".matches(search: search)
        }
        .sorted { ($0.position, $0.number) < ($1.position, $1.number) }
    }

    /// How many tasks of a project still need work.
    public func openTaskCount(in projectID: String) -> Int {
        tasks.filter { $0.projectID == projectID && !$0.status.isClosed }.count
    }

    public func tasks(linkedTo specID: String) -> [BoardTask] {
        tasks.filter { $0.specIDs.contains(specID) }.sorted { $0.number < $1.number }
    }

    /// The specs without repetitions, after checking that a task of the project can be linked to them.
    private func validLinks(_ specIDs: [String], in projectID: String) throws -> [String] {
        try specIDs.reduce(into: []) { valid, id in
            guard let spec = spec(id) else { throw StoreError.notFound("spec") }
            guard spec.projectID == projectID else { throw StoreError.invalid("A task can only be linked to a spec in its own project.") }
            if !valid.contains(id) { valid.append(id) }
        }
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
                        type: TaskType = .task, labels: [String] = [], specIDs: [String] = []) throws -> BoardTask {
        let p = try index(of: projectID, in: projects, "project")
        let title = try requiredTitle(title, "A task needs a title.")
        let labels = try validLabels(labels)
        let specIDs = try validLinks(specIDs, in: projectID)
        var project = projects[p]
        let now = now()
        let task = BoardTask(id: UUID().uuidString, projectID: projectID, number: project.nextNumber, title: title,
                             description: description, status: status, priority: priority, type: type, labels: labels, specIDs: specIDs,
                             position: (column(status, in: projectID).last?.position ?? -1) + 1, owners: [], created: now, updated: now)
        project.nextNumber += 1
        try records.transaction {
            try records.update(project)
            try records.insert(task)
            try records.linkTask(task.id, to: specIDs)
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
        if task.specIDs != old.specIDs { task.specIDs = try validLinks(task.specIDs, in: task.projectID) }
        task.updated = now(after: task.updated)
        let changes = [
            (TaskChange.Field.title, old.title, task.title), (.description, old.description, task.description),
            (.priority, old.priority.apiName, task.priority.apiName), (.type, old.type.rawValue, task.type.rawValue),
            (.labels, old.labelText, task.labelText),
        ].filter { $0.1 != $0.2 }
        try records.transaction {
            try records.update(task)
            for (field, before, after) in changes { try recordChange(of: task.id, field, from: before, to: after, at: task.updated) }
            if task.specIDs != old.specIDs { try records.linkTask(task.id, to: task.specIDs) }
            // Each link is a change of its own, so the log tells exactly which spec was linked or unlinked.
            for id in old.specIDs where !task.specIDs.contains(id) { try recordChange(of: task.id, .spec, from: spec(id)?.title, to: nil, at: task.updated) }
            for id in task.specIDs where !old.specIDs.contains(id) { try recordChange(of: task.id, .spec, from: nil, to: spec(id)?.title, at: task.updated) }
        }
        tasks[i] = task
        logEdit("Task \(key(for: task))", changes.map { ($0.0.rawValue, true) } + [("specs", old.specIDs != task.specIDs)])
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
        let time = now(after: moving.updated)
        let newOwner = moving.status != status && !moving.owners.contains(actor)
        var changed = tasks
        for i in changed.indices {
            if let position = positions[changed[i].id] { changed[i].position = position }
            guard changed[i].id == id else { continue }
            (changed[i].status, changed[i].updated) = (status, time)
            if newOwner { changed[i].owners.append(actor) }
        }
        try records.transaction {
            for (new, old) in zip(changed, tasks) where new != old { try records.update(new) }
            if newOwner { try records.addOwner(actor, to: id) }
            if moving.status != status { try recordChange(of: id, .status, from: moving.status.rawValue, to: status.rawValue, at: time) }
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

    func recordChange(of taskID: String, _ field: TaskChange.Field, from old: String?, to new: String?, at time: Date) throws {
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
}
