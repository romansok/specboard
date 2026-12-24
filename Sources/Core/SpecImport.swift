import Foundation

/// Finds Markdown files and reads them as specs. Nothing is stored here; see `Store.importSpecs`.
public enum SpecImport {
    public struct File: Identifiable, Sendable {
        public let id: String          // full path
        public let title: String       // file name without .md
        public let location: String    // folder, for telling apart files with the same name
        public let body: String?       // nil when the file can't be read
        public let problem: String?
    }

    public struct Result: Sendable {
        public let files: [File]
        public let reachedLimit: Bool
    }

    public static let maxFiles = 500
    static let maxBytes = 2_000_000

    /// Accepts files and folders. Folders are searched with their subfolders,
    /// except hidden ones and node_modules, whose Markdown belongs to other projects.
    public static func scan(_ urls: [URL]) -> Result {
        var found: [(url: URL, location: String)] = []
        var seen = Set<String>()
        var reachedLimit = false

        func add(_ url: URL, _ location: String) {
            guard url.pathExtension.lowercased() == "md", seen.insert(url.standardizedFileURL.path).inserted else { return }
            if found.count == maxFiles { reachedLimit = true } else { found.append((url, location)) }
        }

        for url in urls {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isFolder else {
                add(url, url.deletingLastPathComponent().lastPathComponent)
                continue
            }
            let root = url.standardizedFileURL.resolvingSymlinksInPath()
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                        options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while !reachedLimit, !Task.isCancelled, let item = walker?.nextObject() as? URL {
                if item.lastPathComponent == "node_modules" { walker?.skipDescendants(); continue }
                guard (try? item.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let folder = item.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents.dropFirst(root.pathComponents.count)
                add(item, ([root.lastPathComponent] + folder).joined(separator: "/"))
            }
        }

        let files = found.map { read($0.url, location: $0.location) }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        return Result(files: files, reachedLimit: reachedLimit)
    }

    private static func read(_ url: URL, location: String) -> File {
        // File systems may store accented letters split in two, which would break comparing titles.
        // File names can even hold line breaks, and a title is one line.
        let title = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        func file(_ body: String?, _ problem: String?) -> File {
            File(id: url.standardizedFileURL.path, title: title, location: location, body: body, problem: problem)
        }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxBytes {
            return file(nil, "Too large (over 2 MB)")
        }
        guard let data = try? Data(contentsOf: url) else { return file(nil, "Can't be read") }
        guard let text = decode(data) else { return file(nil, "Not a text file") }
        return file(withoutTitleHeading(text, title: title), nil)
    }

    static func decode(_ data: Data) -> String? {
        let hebrewWindows = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue)))
        var text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else if !data.contains(0) {
            // Older Hebrew files from Windows are often not UTF-8.
            text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: hebrewWindows)
        }
        guard var text else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Export writes the title as a first heading. Dropping it when it repeats the file name keeps
    /// an exported spec identical when it is imported again. Any other heading is left alone.
    static func withoutTitleHeading(_ text: String, title: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard let first = lines.first, first.hasPrefix("# "),
              first.dropFirst(2).trimmingCharacters(in: .whitespaces) == title else { return text }
        var rest = lines.dropFirst()
        if rest.first?.isEmpty == true { rest = rest.dropFirst() }
        return rest.joined(separator: "\n")
    }
}
