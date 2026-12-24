import Core
import Foundation

/// How records look in the API. The names here are a public contract; see docs/API.md.
@MainActor
extension Store {
    func json(_ project: Project) -> [String: Any] {
        ["id": project.id, "key": project.key, "name": project.name]
    }

    func json(_ item: Item) -> [String: Any] {
        ["id": item.id, "key": key(for: item), "projectId": item.projectID, "title": item.title, "description": item.body,
         "status": item.status.rawValue, "priority": item.priority.name, "type": item.kind.rawValue, "labels": item.labelList,
         "specId": item.specID ?? NSNull(), "createdAt": timestamp(item.created), "updatedAt": timestamp(item.updated)]
    }

    func json(_ spec: Spec, withBody: Bool = true) -> [String: Any] {
        var json: [String: Any] = ["id": spec.id, "projectId": spec.projectID, "title": spec.title, "status": spec.status.rawValue,
                                   "createdAt": timestamp(spec.created), "updatedAt": timestamp(spec.updated)]
        if withBody { json["body"] = spec.body }
        return json
    }
}

extension Priority {
    var name: String { label.lowercased() }
}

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

    func has(_ name: String) -> Bool { values[name] != nil }

    func string(_ name: String) throws -> String? {
        guard let value = values[name] else { return nil }
        guard let text = value as? String else { throw StoreError.invalid("\"\(name)\" must be a string.") }
        return text
    }

    /// A name or title: one line, not empty.
    func line(_ name: String) throws -> String? {
        guard let text = try string(name)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !text.isEmpty, !text.contains(where: \.isNewline) else { throw StoreError.invalid("\"\(name)\" must be one line and not empty.") }
        return text
    }

    func required(_ name: String) throws -> String {
        guard let text = try line(name) else { throw StoreError.invalid("\"\(name)\" is required.") }
        return text
    }

    /// Outer nil: the field is absent. Inner nil: it is null.
    func nullable(_ name: String) throws -> String?? {
        values[name] is NSNull ? .some(nil) : try string(name).map { .some($0) }
    }

    func choice<T: CaseIterable>(_ name: String, _ title: (T) -> String) throws -> T? {
        try string(name).map { try parseChoice($0, name, title) }
    }

    func labels(_ name: String) throws -> String? {
        guard let value = values[name] else { return nil }
        guard let list = value as? [String] else { throw StoreError.invalid("\"\(name)\" must be a list of strings.") }
        guard !list.contains(where: { $0.contains(",") || $0.contains(where: \.isNewline) }) else {
            throw StoreError.invalid("A label can't contain a comma or a line break.")
        }
        return list.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

func parseChoice<T: CaseIterable>(_ text: String, _ name: String, _ title: (T) -> String) throws -> T {
    guard let match = T.allCases.first(where: { title($0) == text }) else {
        throw StoreError.invalid("\"\(name)\" must be one of: \(T.allCases.map(title).joined(separator: ", ")).")
    }
    return match
}
