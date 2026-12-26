import Core
import Foundation

/// Turns requests into changes on the same `Store` the windows show, so the app updates by itself.
@MainActor
public struct Router {
    let store: Store

    public init(store: Store) { self.store = store }

    public func respond(to request: Request) -> Response {
        guard request.isFromLocalProgram else {
            return .error(403, "forbidden", "Only programs on this Mac can use the API, not web pages.")
        }
        do {
            guard let route = Route(request.path) else { return .error(404, "not_found", "There is nothing at this address.") }
            return try store.acting(as: try actor(request, at: route)) { try respond(to: request, at: route) }
        } catch let error as StoreError {
            switch error {
            case .notFound: return .error(404, "not_found", error.localizedDescription)
            case .invalid: return .error(400, "invalid", error.localizedDescription)
            case .conflict: return .error(409, "conflict", error.localizedDescription)
            }
        } catch {
            return .error(500, "storage", "The change was not saved: \(error.localizedDescription)")
        }
    }

    /// Requests that don't name an agent belong to the admin, whose programs these are.
    private func actor(_ request: Request, at route: Route) throws -> Actor {
        guard let name = request.agentName else { return .admin }
        let projectID: String? = switch route {
        case .root, .projects, .reusableAgents: nil
        case .project(let ref), .tasks(let ref), .specs(let ref), .agents(let ref), .assignment(_, let ref): try project(ref).id
        case .task(let ref), .comments(let ref), .changes(let ref): try task(ref).projectID
        case .comment(let id): try task(try comment(id).taskID).projectID
        case .spec(let ref): try spec(ref).projectID
        case .agent(let ref): try agent(ref).scope.ownProjectID
        }
        // The list of projects and the reusable agents belong to no project, so there any agent will do.
        let agents = projectID.map { store.agents(in: $0) } ?? store.agents
        guard let agent = agents.first(where: { $0.isNamed(name) }) else {
            if let reusable = store.reusableAgents.first(where: { $0.isNamed(name) }) {
                throw StoreError.invalid("The reusable agent \"\(reusable.name)\" is not assigned to this project.")
            }
            let known = agents.map(\.name).joined(separator: ", ")
            throw StoreError.invalid("There is no agent named \"\(name)\" here. \(known.isEmpty ? "There are no agents yet." : "The agents are: \(known).")")
        }
        return .agent(agent.id)
    }

    private func respond(to request: Request, at route: Route) throws -> Response {
        switch route {
        case .root:
            return try methods(request, ["GET": { ok(["app": "Specboard", "version": 1]) }])
        case .projects:
            return try methods(request, ["GET": { ok(store.projects.map(store.json)) }, "POST": { try createProject(request) }])
        case .project(let ref):
            return try methods(request, [
                "GET": { ok(store.json(try project(ref))) },
                "PATCH": { try editProject(try project(ref), request) },
                "DELETE": { try store.deleteProject(try project(ref).id); return deleted },
            ])
        case .tasks(let projectRef):
            return try methods(request, [
                "GET": { try listTasks(try project(projectRef), request) },
                "POST": { try createTask(try project(projectRef), request) },
            ])
        case .specs(let projectRef):
            return try methods(request, [
                "GET": { try listSpecs(try project(projectRef), request) },
                "POST": { try createSpec(try project(projectRef), request) },
            ])
        case .task(let ref):
            return try methods(request, [
                "GET": { ok(store.json(try task(ref))) },
                "PATCH": { try editTask(try task(ref), request) },
                "DELETE": { try store.deleteTask(try task(ref).id); return deleted },
            ])
        case .comments(let taskRef):
            return try methods(request, [
                "GET": { ok(store.comments(on: try task(taskRef).id).map(store.json)) },
                "POST": { try createComment(try task(taskRef), request) },
            ])
        case .changes(let taskRef):
            return try methods(request, ["GET": { try listChanges(try task(taskRef), request) }])
        case .comment(let id):
            return try methods(request, [
                "GET": { ok(store.json(try comment(id))) },
                "DELETE": { try store.deleteComment(try comment(id).id); return deleted },
            ])
        case .spec(let ref):
            return try methods(request, [
                "GET": { ok(store.json(try spec(ref))) },
                "PATCH": { try editSpec(try spec(ref), request) },
                "DELETE": { try store.deleteSpec(try spec(ref).id); return deleted },
            ])
        case .agents(let projectRef):
            return try methods(request, [
                "GET": { try listAgents(try project(projectRef), request) },
                "POST": { try createAgent(try project(projectRef), request) },
            ])
        case .reusableAgents:
            return try methods(request, [
                "GET": { try listReusableAgents(request) },
                "POST": { try createReusableAgent(request) },
            ])
        case .assignment(let agentRef, let projectRef):
            return try methods(request, [
                "PUT": { try store.assignAgent(agentRef, to: try project(projectRef).id); return ok(store.json(try agent(agentRef))) },
                "DELETE": { try store.unassignAgent(agentRef, from: try project(projectRef).id); return deleted },
            ])
        case .agent(let ref):
            return try methods(request, [
                "GET": { ok(store.json(try agent(ref))) },
                "PATCH": { try editAgent(try agent(ref), request) },
                "DELETE": { try store.deleteAgent(try agent(ref).id); return deleted },
            ])
        }
    }

    private var deleted: Response { Response(status: 204) }
    private func ok(_ json: Any) -> Response { Response(status: 200, json: json) }

    private func methods(_ request: Request, _ handlers: [String: () throws -> Response]) throws -> Response {
        if let handler = handlers[request.method] { return try handler() }
        let allowed = handlers.keys.sorted().joined(separator: ", ")
        var response = Response.error(405, "method_not_allowed", "This address supports: \(allowed).")
        response.headers["Allow"] = allowed
        return response
    }

    // MARK: Finding records. Projects and tasks can also be named by key, such as WEB and WEB-5.

    private func project(_ ref: String) throws -> Project {
        guard let match = store.project(ref) ?? store.projects.first(where: { $0.key == ref.uppercased() }) else { throw StoreError.notFound("project") }
        return match
    }
    private func task(_ ref: String) throws -> BoardTask {
        guard let match = store.task(ref) ?? store.tasks.first(where: { store.key(for: $0) == ref.uppercased() }) else { throw StoreError.notFound("task") }
        return match
    }
    private func spec(_ ref: String) throws -> Spec {
        guard let match = store.spec(ref) else { throw StoreError.notFound("spec") }
        return match
    }

    private func comment(_ id: String) throws -> Comment {
        guard let match = store.comments.first(where: { $0.id == id }) else { throw StoreError.notFound("comment") }
        return match
    }
    private func agent(_ ref: String) throws -> Agent {
        guard let match = store.agent(ref) else { throw StoreError.notFound("agent") }
        return match
    }

    private func filters(_ request: Request, _ allowed: [String]) throws -> [String: String] {
        if let unknown = request.query.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw StoreError.invalid("Unknown filter \"\(unknown)\". Allowed filters: \(allowed.joined(separator: ", ")).")
        }
        return request.query
    }

    /// Protects text written after the caller last read the record, for example by the person using the app.
    private func checkUnchanged(_ fields: Fields, since updated: Date) throws {
        guard let expected = try fields.string("ifUpdatedAt"), expected != timestamp(updated) else { return }
        throw StoreError.conflict("This was changed at \(timestamp(updated)), after the version you have. Read it again before editing.")
    }

    // MARK: Projects

    private func createProject(_ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name", "key"])
        let name = try fields.requiredTitle("name")
        let key = try fields.string("key") ?? store.suggestedKey(for: name)
        return Response(status: 201, json: store.json(try store.addProject(name: name, key: key)))
    }

    private func editProject(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name"])
        if let name = try fields.title("name") { try store.renameProject(project.id, to: name) }
        return ok(store.json(try self.project(project.id)))
    }

    // MARK: Tasks

    private func listTasks(_ project: Project, _ request: Request) throws -> Response {
        let filters = try filters(request, ["status", "specId", "owner", "search"])
        let statuses = try filters["status"].map { [try parseChoice($0, "status", \Status.rawValue)] } ?? Status.allCases
        let tasks = statuses.flatMap { store.column($0, in: project.id, matching: filters["search"] ?? "") }
        return ok(tasks.filter { task in
            (filters["specId"] == nil || task.specID == filters["specId"])
                && (filters["owner"].map { owner in task.owners.contains { store.name(of: $0).caseInsensitiveCompare(owner) == .orderedSame } } ?? true)
        }.map { store.json($0, withDescription: false) })
    }

    private func createTask(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "description", "status", "priority", "type", "labels", "specId"])
        let task = try store.addTask(
            projectID: project.id, title: fields.requiredTitle("title"), description: fields.string("description") ?? "",
            status: fields.choice("status", \.rawValue) ?? .todo, priority: fields.choice("priority", \.apiName) ?? .medium,
            type: fields.choice("type", \.rawValue) ?? .task, labels: fields.strings("labels") ?? [], specID: fields.nullable("specId") ?? nil)
        return Response(status: 201, json: store.json(task))
    }

    private func editTask(_ task: BoardTask, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "description", "status", "before", "priority", "type", "labels", "specId", "edits", "ifUpdatedAt"])
        try checkUnchanged(fields, since: task.updated)
        var changed = task
        if let title = try fields.title("title") { changed.title = title }
        if let description = try fields.text("description", changing: task.description) { changed.description = description }
        if let priority = try fields.choice("priority", \Priority.apiName) { changed.priority = priority }
        if let type = try fields.choice("type", \TaskType.rawValue) { changed.type = type }
        if let labels = try fields.strings("labels") { changed.labels = labels }
        if let specID = try fields.nullable("specId") { changed.specID = specID }
        let status = try fields.choice("status", \Status.rawValue) ?? task.status
        let before = try fields.nullable("before")
        let target = try before.flatMap { $0 }.map(self.task)
        try store.atomically {
            try store.update(changed)
            if status != task.status || before != nil { try store.move(task.id, to: status, before: target?.id) }
        }
        return ok(store.json(try self.task(task.id)))
    }

    private func listChanges(_ task: BoardTask, _ request: Request) throws -> Response {
        let isShort = try filters(request, ["text"])["text"].map { try parseChoice($0, "text", \TextLength.rawValue) } == .short
        return ok(try store.changes(of: task.id).map { store.json($0, isShort: isShort) })
    }

    private func createComment(_ task: BoardTask, _ request: Request) throws -> Response {
        let body = try Fields(request.body, allowed: ["body"]).required("body")
        return Response(status: 201, json: store.json(try store.addComment(to: task.id, body: body)))
    }

    // MARK: Specs

    private func listSpecs(_ project: Project, _ request: Request) throws -> Response {
        let filters = try filters(request, ["status", "search"])
        let status = try filters["status"].map { try parseChoice($0, "status", \SpecStatus.rawValue) }
        let specs = store.specs(in: project.id, matching: filters["search"] ?? "").filter { status == nil || $0.status == status }
        return ok(specs.map { store.json($0, withBody: false) })
    }

    private func createSpec(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "body", "status"])
        let spec = try store.addSpec(projectID: project.id, title: fields.requiredTitle("title"), body: fields.string("body") ?? Spec.template,
                                     status: fields.choice("status", \.rawValue) ?? .draft)
        return Response(status: 201, json: store.json(spec))
    }

    private func editSpec(_ spec: Spec, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "body", "edits", "status", "ifUpdatedAt"])
        try checkUnchanged(fields, since: spec.updated)
        var changed = spec
        if let title = try fields.title("title") { changed.title = title }
        if let body = try fields.text("body", changing: spec.body) { changed.body = body }
        if let status = try fields.choice("status", \SpecStatus.rawValue) { changed.status = status }
        try store.update(changed)
        return ok(store.json(try self.spec(spec.id)))
    }

    // MARK: Agents

    private func listAgents(_ project: Project, _ request: Request) throws -> Response {
        let filters = try filters(request, ["search"])
        return ok(store.agents(in: project.id, matching: filters["search"] ?? "").map { store.json($0, withBody: false) })
    }

    private func listReusableAgents(_ request: Request) throws -> Response {
        let filters = try filters(request, ["category", "search"])
        return ok(store.reusableAgents.filter { agent in
            agent.matches(search: filters["search"] ?? "") && (filters["category"].map(agent.isIn) ?? true)
        }.map { store.json($0, withBody: false) })
    }

    private func createAgent(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name", "body"])
        let agent = try store.addAgent(projectID: project.id, name: fields.requiredTitle("name"), body: fields.required("body"))
        return Response(status: 201, json: store.json(agent))
    }

    private func createReusableAgent(_ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name", "category", "body"])
        let agent = try store.addReusableAgent(name: fields.requiredTitle("name"), category: fields.nullable("category") ?? nil, body: fields.required("body"))
        return Response(status: 201, json: store.json(agent))
    }

    private func editAgent(_ agent: Agent, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name", "category", "body", "edits", "ifUpdatedAt"])
        try checkUnchanged(fields, since: agent.updated)
        var changed = agent
        if let name = try fields.title("name") { changed.name = name }
        if let body = try fields.text("body", changing: agent.body) { changed.body = body }
        let category = try fields.nullable("category")
        try store.atomically {
            try store.update(changed)
            if let category { try store.setCategory(category, of: [agent.id]) }
        }
        return ok(store.json(try self.agent(agent.id)))
    }
}
