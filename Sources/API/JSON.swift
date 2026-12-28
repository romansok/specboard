import Core
import Foundation

/// How records look in the API. The names here are a public contract; see docs/API.md.
@MainActor
extension Store {
    func json(_ project: Project) -> [String: Any] {
        ["id": project.id, "key": project.key, "name": project.name]
    }

    func json(_ task: BoardTask, withDescription: Bool = true) -> [String: Any] {
        var json: [String: Any] = ["id": task.id, "key": key(for: task), "projectId": task.projectID, "title": task.title,
                                   "status": task.status.rawValue, "priority": task.priority.apiName, "type": task.type.rawValue, "labels": task.labels,
                                   "specIds": task.specIDs, "specId": task.specIDs.first ?? NSNull(), "owners": task.owners.map(name),
                                   "commentCount": comments(on: task.id).count, "createdAt": timestamp(task.created), "updatedAt": timestamp(task.updated)]
        if withDescription { json["description"] = task.description }
        return json
    }

    func json(_ spec: Spec, withBody: Bool = true) -> [String: Any] {
        var json: [String: Any] = ["id": spec.id, "projectId": spec.projectID, "title": spec.title, "status": spec.status.rawValue,
                                   "createdAt": timestamp(spec.created), "updatedAt": timestamp(spec.updated)]
        if withBody { json["body"] = spec.body }
        return json
    }

    func json(_ change: TaskChange, isShort: Bool = false) -> [String: Any] {
        func value(_ text: String?) -> Any {
            guard let text else { return NSNull() }
            return isShort && text.count > 200 ? text.prefix(200) + "…" : text
        }
        return ["author": change.author, "field": change.field.rawValue, "from": value(change.old), "to": value(change.new), "changedAt": timestamp(change.time)]
    }

    func json(_ comment: Comment) -> [String: Any] {
        ["id": comment.id, "taskId": comment.taskID, "author": comment.author, "body": comment.body, "createdAt": timestamp(comment.created)]
    }

    func json(_ agent: Agent, withBody: Bool = true) -> [String: Any] {
        ["id": agent.id, "type": agent.scope.isReusable ? "reusable" : "project", "projects": agent.scope.projectIDs.compactMap { project($0)?.key },
         "projectId": agent.scope.ownProjectID ?? NSNull(), "category": agent.category ?? NSNull(), "name": agent.name, withBody ? "body" : "summary": withBody ? agent.body : agent.summary,
         "createdAt": timestamp(agent.created), "updatedAt": timestamp(agent.updated)]
    }
}

/// How much of a long text a list returns.
enum TextLength: String, CaseIterable { case short, full }

/// UTC with milliseconds, such as 2026-12-24T13:26:10.224Z. Rounded, so a time reads the same after a restart.
func timestamp(_ date: Date) -> String {
    let ms = Int((date.timeIntervalSince1970 * 1000).rounded())
    let seconds = Date(timeIntervalSince1970: Double(ms / 1000)).formatted(.iso8601)
    return seconds.dropLast() + String(format: ".%03dZ", ms % 1000)
}

/// Reads a JSON body strictly: a wrong type or an unknown field is refused, so a typo is never ignored.
struct Fields {
    private let values: [String: Any]

    init(_ body: Data, allowed: [String]) throws {
        guard let values = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw StoreError.invalid("The body must be a JSON object.")
        }
        if let unknown = values.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw StoreError.invalid("Unknown field \"\(unknown)\". Allowed fields: \(allowed.joined(separator: ", ")).")
        }
        self.values = values
    }

    func string(_ name: String) throws -> String? {
        guard let value = values[name] else { return nil }
        guard let text = value as? String else { throw StoreError.invalid("\"\(name)\" must be a string.") }
        return text
    }

    /// Any text, even an empty one, as long as it was sent.
    func required(_ name: String) throws -> String {
        guard let text = try string(name) else { throw StoreError.invalid("\"\(name)\" is required.") }
        return text
    }

    /// A long text after the request: sent in full as `name`, or as `edits` to parts of the current one. Nil if it isn't changed.
    func text(_ name: String, changing current: String) throws -> String? {
        guard let value = values["edits"] else { return try string(name) }
        guard values[name] == nil else { throw StoreError.invalid("Send \"\(name)\" or \"edits\", not both.") }
        guard let list = value as? [[String: String]], list.allSatisfy({ Set($0.keys) == ["find", "replace"] }) else {
            throw StoreError.invalid("\"edits\" must be a list of objects with \"find\" and \"replace\", both strings.")
        }
        return try current.applying(list.map { TextEdit(find: $0["find"]!, replace: $0["replace"]!) })
    }

    /// A name or title. The app may save an empty one while the user is typing, but a program has no reason to.
    func title(_ name: String) throws -> String? {
        guard let text = try string(name)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !text.isEmpty else { throw StoreError.invalid("\"\(name)\" can't be empty.") }
        return text
    }

    func requiredTitle(_ name: String) throws -> String {
        guard let text = try title(name) else { throw StoreError.invalid("\"\(name)\" is required.") }
        return text
    }

    /// Outer nil: the field is absent. Inner nil: it is null.
    func nullable(_ name: String) throws -> String?? {
        values[name] is NSNull ? .some(nil) : try string(name).map { .some($0) }
    }

    /// The specs of a task: a list as "specIds", or a single one as "specId", from before a task could have several. Nil if neither was sent.
    func specIDs() throws -> [String]? {
        guard let single = try nullable("specId") else { return try strings("specIds") }
        guard values["specIds"] == nil else { throw StoreError.invalid("Send \"specIds\" or \"specId\", not both.") }
        return single.map { [$0] } ?? []
    }

    func choice<T: CaseIterable>(_ name: String, _ title: (T) -> String) throws -> T? {
        try string(name).map { try parseChoice($0, name, title) }
    }

    func strings(_ name: String) throws -> [String]? {
        guard let value = values[name] else { return nil }
        guard let list = value as? [String] else { throw StoreError.invalid("\"\(name)\" must be a list of strings.") }
        return list
    }
}

func parseChoice<T: CaseIterable>(_ text: String, _ name: String, _ title: (T) -> String) throws -> T {
    guard let match = T.allCases.first(where: { title($0) == text }) else {
        throw StoreError.invalid("\"\(name)\" must be one of: \(T.allCases.map(title).joined(separator: ", ")).")
    }
    return match
}
