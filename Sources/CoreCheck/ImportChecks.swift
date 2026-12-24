import Core
import Foundation

/// A folder with subfolders, odd encodings, and files that must be left out.
@MainActor
func checkImport(in dir: URL) throws {
    let root = dir.appendingPathComponent("docs"), fm = FileManager.default
    func put(_ path: String, _ data: Data) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    try put("מפרט 2.md", Data("# מפרט 2\n\nתוכן".utf8))
    try put("מפרט 10.md", Data("# כותרת אחרת\nתוכן".utf8))
    try put("sub/deep/Notes.MD", Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb".utf8))
    try put("sub/windows.md", Data([0xF9, 0xEC, 0xE5, 0xED]))
    try put("two\nlines.md", Data("x".utf8))
    try put("utf16.md", "עברית".data(using: .utf16)!)
    try put("locked.md", Data("x".utf8))
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: root.appendingPathComponent("locked.md").path)
    try put("binary.md", Data([1, 0, 2]))
    try put("big.md", Data(count: 2_000_001))
    for skipped in ["a.txt", ".hidden.md", ".git/x.md", "node_modules/p/README.md"] { try put(skipped, Data("no".utf8)) }

    let files = SpecImport.scan([root, root.appendingPathComponent("מפרט 2.md")]).files
    func file(_ title: String) -> SpecImport.File? { files.first { $0.title == title } }
    check(files.map(\.title) == ["big", "binary", "locked", "Notes", "two lines", "utf16", "windows", "מפרט 2", "מפרט 10"], "finds .md in subfolders once each, sorted")
    check(file("מפרט 2")?.body == "תוכן" && file("מפרט 10")?.body == "# כותרת אחרת\nתוכן", "drops only a heading that repeats the file name")
    check(file("Notes")?.body == "a\nb" && file("windows")?.body == "שלום", "line endings and old Hebrew encoding")
    check(file("Notes")?.location == "docs/sub/deep", "shows the folder")
    check(file("binary")?.body == nil && file("big")?.body == nil && file("big")?.problem != nil && file("locked")?.problem == "Can't be read" && file("utf16")?.body == "עברית", "unreadable files are reported")

    var store: Store! = try Store(directory: dir.appendingPathComponent("import"))
    let p = try store.addProject(name: "p", key: "P")
    check(try store.importSpecs(files, into: p.id).count == 6, "imports readable files")
    let titles = store.specs.map(\.title)
    store = nil
    store = try Store(directory: dir.appendingPathComponent("import"))
    check(titles == ["Notes", "two lines", "utf16", "windows", "מפרט 2", "מפרט 10"] && store.specs.map(\.title) == titles, "imported specs and order survive a restart")
    check(refusal { try store.importSpecs(files, into: "missing") } == .notFound("project") && store.specs.count == 6, "a failed import adds nothing")
}

@MainActor
func checkImportLimit(in dir: URL) throws {
    let many = dir.appendingPathComponent("many")
    try FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
    for n in 0...SpecImport.maxFiles { try Data().write(to: many.appendingPathComponent("\(n).md")) }
    let result = SpecImport.scan([many])
    check(result.reachedLimit && result.files.count == SpecImport.maxFiles, "a huge folder stops at the limit and says so")
    try FileManager.default.removeItem(at: many.appendingPathComponent("0.md"))
    check(!SpecImport.scan([many]).reachedLimit, "a folder exactly at the limit is complete")
}
