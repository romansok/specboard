import Foundation

/// One thing the assistant can do: a request to the API, described well enough to call it correctly.
struct Tool {
    enum Method: String {
        case read = "GET", create = "POST", update = "PATCH", assign = "PUT"
        // There is no delete, on purpose: only the person using the app can delete.
    }

    struct Argument {
        enum Place { case path, query, body, caller }
        let name: String
        let place: Place
        let schema: [String: Any]
        var isRequired = false
        /// Sent when the assistant leaves the argument out.
        var fallback: String?
    }

    let name: String
    let title: String
    let description: String
    let method: Method
    /// Parts of the address. A part in braces is replaced by the argument with that name.
    let path: [String]
    var arguments: [Argument] = []
    /// Fields left out of a list, because all its items share them or they are a second name for the same record.
    var leavesOut: [String] = []
    /// A long text this tool replaces. The caller has to show it read the latest version.
    var replacedText: String?

    var json: [String: Any] {
        ["name": name, "title": title, "description": description,
         "inputSchema": [
            "type": "object", "properties": Dictionary(uniqueKeysWithValues: arguments.map { ($0.name, $0.schema) }),
            "required": arguments.filter(\.isRequired).map(\.name), "additionalProperties": false,
         ] as [String: Any],
         "annotations": [
            "readOnlyHint": method == .read, "destructiveHint": method == .update,
            "idempotentHint": method != .create, "openWorldHint": false,
         ]]
    }

    /// Runs the tool and returns the API's JSON as text.
    func run(_ sent: [String: Any], on app: AppConnection) async throws -> String {
        let values = sent.merging(arguments.compactMap { argument in argument.fallback.map { (argument.name, $0) } }) { given, _ in given }
        if let unknown = values.keys.sorted().first(where: { name in !arguments.contains { $0.name == name } }) {
            throw ToolError("Unknown argument \"\(unknown)\". Allowed: \(arguments.map(\.name).joined(separator: ", ")).")
        }
        if let missing = arguments.first(where: { $0.isRequired && values[$0.name] == nil }) {
            throw ToolError("\"\(missing.name)\" is required.")
        }
        if let replacedText, values[replacedText] != nil, values["ifUpdatedAt"] == nil {
            throw ToolError("To replace \"\(replacedText)\", also send \"ifUpdatedAt\" with the updatedAt you got when you last read it, so newer edits aren't lost.")
        }
        func text(_ name: String) throws -> String {
            guard let text = values[name] as? String, !text.isEmpty else { throw ToolError("\"\(name)\" must be a string and not empty.") }
            return text
        }
        let address = try path.map { $0.hasPrefix("{") ? try text(String($0.dropFirst().dropLast())) : $0 }
        guard !address.contains(where: { [".", ".."].contains($0) || $0.contains("/") }) else { throw ToolError("An id or key can't contain a slash or be only dots.") }
        var query: [String: String] = [:], body: [String: Any] = [:]
        for argument in arguments where values[argument.name] != nil {
            switch argument.place {
            case .path, .caller: break
            case .query: query[argument.name] = try text(argument.name)
            case .body: body[argument.name] = values[argument.name]
            }
        }
        let data = try await app.send(method.rawValue, address, query: query, body: method == .read ? nil : body,
                                      agent: try arguments.first { $0.place == .caller && values[$0.name] != nil }.map { try text($0.name) })
        return String(decoding: try trimmed(data, sent: sent), as: UTF8.self)
    }

    /// Everything a tool returns fills the assistant's memory, so what it already has or didn't ask for is left out.
    private func trimmed(_ data: Data, sent: [String: Any]) throws -> Data {
        var answer = try JSONSerialization.jsonObject(with: data)
        if let list = answer as? [[String: Any]] {
            answer = list.map { item in item.filter { !leavesOut.contains($0.key) } }
        } else if method != .read, var record = answer as? [String: Any] {
            for text in ["body", "description"] where (record[text] as? String)?.isEmpty == false {
                record[text] = nil
                // The time of a text it hasn't seen would let the assistant replace a newer edit without reading it.
                if sent[text] == nil { record["updatedAt"] = nil }
            }
            answer = record
        }
        return try JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
