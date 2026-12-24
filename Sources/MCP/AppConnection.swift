import API
import Foundation

/// A problem the assistant should read, and can often fix or explain.
public struct ToolError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Sends requests to the open app through its local API.
public struct AppConnection: Sendable {
    private static let notOpen = ToolError("Specboard isn't open. Ask the user to open the app, then try again.")
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.connectionProxyDictionary = [:]    // The app is on this Mac, never behind a proxy.
        settings.timeoutIntervalForRequest = 20
        return URLSession(configuration: settings)
    }()

    private let folder: URL
    public init(folder: URL) { self.folder = folder }

    /// Returns the JSON of the answer. `path` is relative to the API's address.
    func send(_ method: String, _ path: [String], query: [String: String] = [:], body: [String: Any]? = nil, agent: String? = nil) async throws -> Data {
        // Read every time: the app may have been opened again at another address.
        guard let address = ConnectionFile(in: folder).read(), ["127.0.0.1", "localhost"].contains(address.host()) else { throw Self.notOpen }
        // After the app closes, another program could be using its port. Nothing is sent before this check.
        let hello = try await exchange("GET", address)
        guard (try? JSONSerialization.jsonObject(with: hello.data) as? [String: Any])?["app"] as? String == "Specboard" else { throw Self.notOpen }

        var url = path.reduce(address) { $0.appending(component: $1) }
        if !query.isEmpty {
            // "+" would be read as a space.
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            url = parts.url!
        }
        let answer = try await exchange(method, url, body: body.map { try JSONSerialization.data(withJSONObject: $0) }, agent: agent)
        guard answer.status < 300 else { throw ToolError(Self.errorMessage(answer.data) ?? "The app answered with an error (\(answer.status)).") }
        return answer.data
    }

    private func exchange(_ method: String, _ url: URL, body: Data? = nil, agent: String? = nil) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: url)
        (request.httpMethod, request.httpBody) = (method, body)
        request.setValue(agent?.addingPercentEncoding(withAllowedCharacters: .alphanumerics), forHTTPHeaderField: "X-Specboard-Agent")
        do {
            let (data, response) = try await Self.session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            throw Self.notOpen
        } catch {
            throw ToolError("The app didn't answer: \(error.localizedDescription) If this was a change, read the record to see whether it was made.")
        }
    }

    private static func errorMessage(_ data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String
    }
}
