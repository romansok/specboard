import Foundation

/// Tells local programs where the API is, since the port can change.
public struct ConnectionFile {
    public let location: URL

    public init(in folder: URL) { location = folder.appendingPathComponent("api.json") }

    /// The address the app wrote when it last opened. It may be closed by now.
    public func read() -> URL? {
        let json = (try? Data(contentsOf: location)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        return (json?["url"] as? String).flatMap(URL.init(string:))
    }

    func write(_ url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: ["url": url.absoluteString], options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: location, options: .atomic)
    }
}
