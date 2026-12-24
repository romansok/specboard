import Foundation

public enum DataFolder {
    /// Where everything is kept. SPECBOARD_DATA_DIR replaces it, so tests can run without touching real data.
    public static func location(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["SPECBOARD_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("Specboard")
    }
}
