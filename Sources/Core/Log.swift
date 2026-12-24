import Foundation

/// A text log of what the app did, for finding out what went wrong. It names agents, but never holds the text of tasks, comments, specs or agents.
///
/// Takes at most twice `maxFileSize` on disk: a full file becomes the previous one, replacing the one before it.
public final class Log: Sendable {
    /// For checks, and anything else that doesn't need a log.
    public static let disabled = Log(file: nil, maxFileSize: 0)

    public let file: URL?
    private let previousFile: URL?
    private let maxFileSize: Int
    private let queue = DispatchQueue(label: "specboard.log", qos: .utility)
    private static let maxMessageLength = 1000

    public convenience init(directory: URL, maxFileSize: Int = 100_000_000) {
        self.init(file: directory.appendingPathComponent("logs/specboard.log"), maxFileSize: maxFileSize)
    }

    private init(file: URL?, maxFileSize: Int) {
        self.file = file
        self.maxFileSize = maxFileSize
        previousFile = file?.deletingLastPathComponent().appendingPathComponent("specboard.previous.log")
    }

    public func info(_ message: String) { write("INFO ", message) }
    public func info(_ message: String, _ error: Error) { write("INFO ", "\(message): \(Self.describe(error))") }
    public func error(_ message: String) { write("ERROR", message) }
    public func error(_ message: String, _ error: Error) { write("ERROR", "\(message): \(Self.describe(error))") }

    /// Waits until everything logged so far is in the file.
    public func flush() { queue.sync {} }

    /// System errors can quote a file name, which may be the title of a spec, so only their code is kept.
    private static func describe(_ error: Error) -> String {
        if error is StoreError || error is DatabaseError { return error.localizedDescription }
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    private func write(_ level: String, _ message: String) {
        guard file != nil else { return }
        let time = Date()
        queue.async { [self] in
            // One line per entry, even if a request contains line breaks.
            let text = message.prefix(Self.maxMessageLength).split(whereSeparator: \.isNewline).joined(separator: " ")
            let stamp = time.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
            append(Data("\(stamp) \(level) \(text)\n".utf8))
        }
    }

    /// A log that can't be written must not get in the way of the app, so failures are ignored.
    /// The file is opened each time, so deleting it while the app is open is fine.
    private func append(_ line: Data) {
        guard let file, let previousFile else { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        if size > 0, size + line.count > maxFileSize {
            // Replaces the previous file. If that fails, stop writing instead of growing past the limit.
            guard rename(file.path, previousFile.path) == 0 else { return }
        }
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }
}
