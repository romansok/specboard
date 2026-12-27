import Foundation

/// Speaks the Model Context Protocol: one JSON-RPC message in, at most one out.
///
/// Supports the current revision, where every request carries its version, and the earlier ones,
/// which open with an `initialize` handshake. Nothing is remembered between messages.
public struct MCPServer: Sendable {
    static let currentVersion = "2026-07-28"
    static let handshakeVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let meta = "io.modelcontextprotocol/"
    private static let instructions = """
    Specboard is the user's task board and spec editor, open on their Mac. Changes appear on their screen right away.
    The board is for spec-driven development. A spec is a Markdown document that says what to build. Write it first as a draft, \
    set it to ready only after the user approves it, then make tasks linked to it (keys such as WEB-5) and build. \
    Set it to implemented when everything in it was built and checked.
    An agent is a name with Markdown instructions. A project agent works only in its project. \
    A reusable agent works in every project it is assigned to, and is kept in a category, such as Development. \
    Work on tasks and specs is done as an agent: choose one with list_agents, \
    read it with get_agent, follow its instructions, and send its name as actingAs with every call. \
    A task can need several agents: do each part as the agent it belongs to. \
    Agents talk to each other and to the user in the comments of a task (commentCount says how many there are).
    If no agent fits, look in list_reusable_agents, then ask the user whether to assign one of those or create a new one. The user is called admin.
    Lists and answers to changes leave out long texts. Read one in full with get_spec, get_task or get_agent.
    To change part of a text, send edits to update_spec, update_task or update_agent instead of the whole text.
    The user may edit at the same time, so read a record right before replacing its whole text.
    Texts are Markdown. A ```mermaid block in a spec, agent or comment is shown as a diagram.
    Write in the language the project already uses.
    Nothing can be deleted here. If something should be deleted, tell the user, who can do it in the app.
    """

    private struct Failure: Error {
        let code: Int, message: String
        var data: [String: Any]?
        static func invalidParams(_ message: String) -> Failure { Failure(code: -32602, message: message) }
    }

    private let app: AppConnection
    private let version: String

    public init(app: AppConnection, version: String) { (self.app, self.version) = (app, version) }

    /// Nil when the message needs no answer.
    public func answer(_ message: Data) async -> Data? {
        guard let json = try? JSONSerialization.jsonObject(with: message, options: .fragmentsAllowed) else {
            return encode(id: NSNull(), failure: Failure(code: -32700, message: "This is not valid JSON."))
        }
        guard let request = json as? [String: Any], let method = request["method"] as? String else {
            return encode(id: NSNull(), failure: Failure(code: -32600, message: "This is not a JSON-RPC request."))
        }
        guard let id = request["id"] else { return nil }    // A notification
        do {
            let params = request["params"] as? [String: Any] ?? [:]
            return encode(["jsonrpc": "2.0", "id": id, "result": try await result(of: method, params)])
        } catch {
            return encode(id: id, failure: error as? Failure ?? Failure(code: -32603, message: error.localizedDescription))
        }
    }

    private func result(of method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let meta = params["_meta"] as? [String: Any]
        guard let requested = meta?[Self.meta + "protocolVersion"] else {
            return try await handshakeResult(of: method, params)
        }
        guard requested as? String == Self.currentVersion else {
            throw Failure(code: -32022, message: "Unsupported protocol version", data: ["supported": [Self.currentVersion], "requested": requested])
        }
        guard meta?[Self.meta + "clientCapabilities"] is [String: Any] else {
            throw Failure.invalidParams("\(Self.meta)clientCapabilities is required in _meta.")
        }
        var result: [String: Any]
        switch method {
        case "server/discover":
            result = cacheable(["supportedVersions": [Self.currentVersion], "capabilities": capabilities, "instructions": Self.instructions])
        case "tools/list": result = cacheable(toolList)
        case "tools/call": result = try await call(params)
        default: throw unknown(method)
        }
        result["resultType"] = "complete"
        result["_meta"] = [Self.meta + "serverInfo": serverInfo]
        return result
    }

    /// For clients that use the revisions before 2026-07-28.
    private func handshakeResult(of method: String, _ params: [String: Any]) async throws -> [String: Any] {
        switch method {
        case "initialize":
            let version = (params["protocolVersion"] as? String).flatMap { Self.handshakeVersions.contains($0) ? $0 : nil } ?? Self.handshakeVersions[0]
            return ["protocolVersion": version, "capabilities": capabilities, "serverInfo": serverInfo, "instructions": Self.instructions]
        case "ping": return [:]
        case "tools/list": return toolList
        case "tools/call": return try await call(params)
        case "server/discover": throw Failure.invalidParams("\(Self.meta)protocolVersion is required in _meta.")
        default: throw unknown(method)
        }
    }

    private var capabilities: [String: Any] { ["tools": [String: Any]()] }
    private var serverInfo: [String: Any] { ["name": "specboard", "title": "Specboard", "version": version] }
    private var toolList: [String: Any] { ["tools": Tool.all.map(\.json)] }
    private func unknown(_ method: String) -> Failure { Failure(code: -32601, message: "Method not found: \(method)") }

    /// The tools change only when the app is updated.
    private func cacheable(_ result: [String: Any]) -> [String: Any] { result.merging(["ttlMs": 3_600_000, "cacheScope": "public"]) { $1 } }

    private func call(_ params: [String: Any]) async throws -> [String: Any] {
        guard let name = params["name"] as? String, let tool = Tool.all.first(where: { $0.name == name }) else {
            throw Failure.invalidParams("Unknown tool: \(params["name"] ?? "none")")
        }
        guard let arguments = (params["arguments"] ?? [String: Any]()) as? [String: Any] else {
            throw Failure.invalidParams("The arguments must be an object.")
        }
        func content(_ text: String, isError: Bool) -> [String: Any] { ["content": [["type": "text", "text": text]], "isError": isError] }
        // Problems with the call itself go back as a result, so the assistant can read them and try again.
        do { return content(try await tool.run(arguments, on: app), isError: false) } catch { return content(error.localizedDescription, isError: true) }
    }

    private func encode(id: Any, failure: Failure) -> Data {
        var error: [String: Any] = ["code": failure.code, "message": failure.message]
        error["data"] = failure.data
        return encode(["jsonrpc": "2.0", "id": id, "error": error])
    }

    /// Always one line, as the protocol requires.
    private func encode(_ message: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }
}
