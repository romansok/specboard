import Foundation

public struct Request {
    public var method: String
    public var path: [String]
    public var query: [String: String]
    public var headers: [String: String]      // names in lower case
    public var body: Data

    public init(method: String, path: [String], query: [String: String], headers: [String: String], body: Data) {
        (self.method, self.path, self.query, self.headers, self.body) = (method, path, query, headers, body)
    }

    public static let agentHeader = "X-Specboard-Agent"

    /// The agent the caller says it is. Encoded like a web address, so it can hold any letters.
    var agentName: String? { headers[Self.agentHeader.lowercased()].map { $0.removingPercentEncoding ?? $0 } }

    /// False for requests made by a web page open in a browser. Those can reach this Mac's own address too.
    var isFromLocalProgram: Bool {
        // Browsers name the page's site in these headers, and pages can't remove them. "none" is an address the person typed.
        guard headers["origin"] == nil, headers["sec-fetch-site"] ?? "none" == "none" else { return false }
        // A site can point its own domain at 127.0.0.1, but the Host header still names that domain.
        let host = headers["host"]?.split(separator: ":").first?.lowercased()
        return host == "127.0.0.1" || host == "localhost"
    }
}

public struct Response {
    public var status: Int
    public var json: Any?
    public var headers: [String: String] = [:]

    static func error(_ status: Int, _ code: String, _ message: String) -> Response {
        Response(status: status, json: ["error": ["code": code, "message": message]])
    }

    /// For the log: the status, and why the request was refused.
    var summary: String {
        guard let error = (json as? [String: Any])?["error"] as? [String: String], let message = error["message"] else { return "\(status)" }
        return "\(status) \(message)"
    }

    private static let reasons = [200: "OK", 201: "Created", 204: "No Content", 400: "Bad Request", 403: "Forbidden",
                                  404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 411: "Length Required",
                                  413: "Content Too Large", 431: "Request Header Fields Too Large", 500: "Internal Server Error"]

    /// The bytes to send. Each connection carries one request, which keeps the server simple.
    func encoded() -> Data {
        let body = json.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) } ?? Data()
        var head = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "")\r\nConnection: close\r\nCache-Control: no-store\r\n"
        if status != 204 { head += "Content-Length: \(body.count)\r\n" }
        if json != nil { head += "Content-Type: application/json; charset=utf-8\r\n" }
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        return Data((head + "\r\n").utf8) + body
    }
}

enum RequestParser {
    static let maxHead = 64 * 1024
    static let maxBody = 10 * 1024 * 1024

    enum Result {
        case incomplete(expectsContinue: Bool)
        case complete(Request)
        case refused(Response)
    }

    static func parse(_ data: Data) -> Result {
        guard let end = data.prefix(maxHead).range(of: Data("\r\n\r\n".utf8)) else {
            return data.count >= maxHead ? .refused(.error(431, "invalid", "The request headers are too large.")) : .incomplete(expectsContinue: false)
        }
        let malformed = Result.refused(.error(400, "invalid", "This is not a valid HTTP request."))
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return malformed }
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1."), start[1].hasPrefix("/") else { return malformed }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return malformed }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else {
            return .refused(.error(411, "invalid", "Send the body with a Content-Length header."))
        }
        guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return malformed }
        guard length <= maxBody else { return .refused(.error(413, "too_large", "The request body is over 10 MB.")) }
        let body = data[end.upperBound...]
        guard body.count >= length else {
            return .incomplete(expectsContinue: headers["expect"]?.lowercased() == "100-continue")
        }

        let target = start[1].split(separator: "?", maxSplits: 1)
        let path = target[0].split(separator: "/").map { $0.removingPercentEncoding }
        guard !path.contains(nil) else { return malformed }
        var query: [String: String] = [:]
        for pair in target.count > 1 ? target[1].split(separator: "&") : [] {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            }
            guard let name = parts[0], let value = parts.count > 1 ? parts[1] : "" else { return malformed }
            query[name] = value
        }
        return .complete(Request(method: String(start[0]), path: path.compactMap { $0 }, query: query, headers: headers, body: Data(body.prefix(length))))
    }
}
