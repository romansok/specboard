import Core
import Foundation

/// Turns requests into changes on the same `Store` the windows show, so the app updates by itself.
@MainActor
public struct Router {
    let store: Store
    let accessKey: String

    public init(store: Store, accessKey: String) {
        (self.store, self.accessKey) = (store, accessKey)
    }

    public func respond(to request: Request) -> Response {
        guard isAuthorized(request) else {
            var response = Response.error(401, "unauthorized", "Send the access key in the header \"Authorization: Bearer <key>\".")
            response.headers["WWW-Authenticate"] = "Bearer"
            return response
        }
        do {
            return try route(request)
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

    private func isAuthorized(_ request: Request) -> Bool {
        let sent = Array((request.headers["authorization"] ?? "").utf8), expected = Array("Bearer \(accessKey)".utf8)
        // Compares every byte, so timing doesn't reveal how much of a guess was right.
        return sent.count == expected.count && zip(sent, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func route(_ request: Request) throws -> Response {
        let path = request.path
        guard path.first == "v1" else { return unknownPath }
        let id = path.count > 2 ? path[2] : ""
        switch (path.count, path.count > 1 ? path[1] : "", path.count > 3 ? path[3] : "") {
        case (1, _, _):
            return try methods(request, ["GET": { ok(["app": "Specboard", "version": 1]) }])
        case (2, "projects", _):
            return try methods(request, ["GET": { ok(store.projects.map(store.json)) }, "POST": { try createProject(request) }])
        case (3, "projects", _):
            return try methods(request, [
                "GET": { ok(store.json(try project(id))) },
                "PATCH": { try editProject(try project(id), request) },
                "DELETE": { try store.deleteProject(try project(id).id); return Response(status: 204) },
            ])
        case (4, "projects", "tasks"):
            return try methods(request, ["GET": { try listTasks(try project(id), request) }, "POST": { try createTask(try project(id), request) }])
        case (4, "projects", "specs"):
            return try methods(request, ["GET": { try listSpecs(try project(id), request) }, "POST": { try createSpec(try project(id), request) }])
        case (3, "tasks", _):
            return try methods(request, [
                "GET": { ok(store.json(try task(id))) },
                "PATCH": { try editTask(try task(id), request) },
                "DELETE": { try store.deleteItem(try task(id).id); return Response(status: 204) },
            ])
        case (3, "specs", _):
            return try methods(request, [
                "GET": { ok(store.json(try spec(id))) },
                "PATCH": { try editSpec(try spec(id), request) },
                "DELETE": { try store.deleteSpec(try spec(id).id); return Response(status: 204) },
            ])
        default:
            return unknownPath
        }
    }

    private var unknownPath: Response { .error(404, "not_found", "There is nothing at this address.") }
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
    private func task(_ ref: String) throws -> Item {
        guard let match = store.item(ref) ?? store.items.first(where: { store.key(for: $0) == ref.uppercased() }) else { throw StoreError.notFound("task") }
        return match
    }
    private func spec(_ ref: String) throws -> Spec {
        guard let match = store.spec(ref) else { throw StoreError.notFound("spec") }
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
        let name = try fields.required("name")
        let key = try fields.string("key") ?? store.suggestedKey(for: name)
        return Response(status: 201, json: store.json(try store.addProject(name: name, key: key)))
    }

    private func editProject(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["name"])
        if let name = try fields.line("name") { try store.renameProject(project.id, to: name) }
        return ok(store.json(try self.project(project.id)))
    }

    // MARK: Tasks

    private func listTasks(_ project: Project, _ request: Request) throws -> Response {
        let filters = try filters(request, ["status", "specId", "search"])
        let statuses = try filters["status"].map { [try parseChoice($0, "status", \Status.rawValue)] } ?? Status.allCases
        let items = statuses.flatMap { store.column($0, in: project.id, matching: filters["search"] ?? "") }
        return ok(items.filter { filters["specId"] == nil || $0.specID == filters["specId"] }.map(store.json))
    }

    private func createTask(_ project: Project, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "description", "status", "priority", "type", "labels", "specId"])
        let item = try store.addItem(
            projectID: project.id, title: fields.required("title"), body: fields.string("description") ?? "",
            status: fields.choice("status", \.rawValue) ?? .todo, priority: fields.choice("priority", \.name) ?? .medium,
            kind: fields.choice("type", \.rawValue) ?? .task, labels: fields.labels("labels") ?? "", specID: fields.nullable("specId") ?? nil)
        return Response(status: 201, json: store.json(item))
    }

    private func editTask(_ task: Item, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "description", "status", "before", "priority", "type", "labels", "specId", "ifUpdatedAt"])
        try checkUnchanged(fields, since: task.updated)
        var item = task
        if let title = try fields.line("title") { item.title = title }
        if let body = try fields.string("description") { item.body = body }
        if let priority = try fields.choice("priority", \Priority.name) { item.priority = priority }
        if let kind = try fields.choice("type", \Kind.rawValue) { item.kind = kind }
        if let labels = try fields.labels("labels") { item.labels = labels }
        if let specID = try fields.nullable("specId") { item.specID = specID }
        let status = try fields.choice("status", \Status.rawValue) ?? task.status
        let before = try fields.nullable("before")
        let target = try before.flatMap { $0 }.map(self.task)
        if let target, target.projectID != task.projectID || target.status != status || target.id == task.id {
            throw StoreError.invalid("\"before\" must be another task in the same project and column.")
        }
        try store.atomically {
            try store.update(item)
            if status != task.status || before != nil { try store.move(task.id, to: status, before: target?.id) }
        }
        return ok(store.json(try self.task(task.id)))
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
        let spec = try store.addSpec(projectID: project.id, title: fields.required("title"), body: fields.string("body") ?? Spec.template,
                                     status: fields.choice("status", \.rawValue) ?? .draft)
        return Response(status: 201, json: store.json(spec))
    }

    private func editSpec(_ spec: Spec, _ request: Request) throws -> Response {
        let fields = try Fields(request.body, allowed: ["title", "body", "status", "ifUpdatedAt"])
        try checkUnchanged(fields, since: spec.updated)
        var changed = spec
        if let title = try fields.line("title") { changed.title = title }
        if let body = try fields.string("body") { changed.body = body }
        if let status = try fields.choice("status", \SpecStatus.rawValue) { changed.status = status }
        try store.update(changed)
        return ok(store.json(try self.spec(spec.id)))
    }
}
