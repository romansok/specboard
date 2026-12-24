import Core
import Foundation

/// Size limit, one line per entry, and nothing the user wrote.
@MainActor
func checkLog(in dir: URL) throws {
    let folder = dir.appendingPathComponent("log"), limit = 20_000
    let log = Log(directory: folder, maxFileSize: limit)
    let current = log.file!, previous = current.deletingLastPathComponent().appendingPathComponent("specboard.previous.log")
    func text(_ url: URL) -> String { log.flush(); return (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    let store = try Store(directory: folder, log: log)
    let p = try store.addProject(name: "secret-name", key: "LOG")
    var task = try store.addTask(projectID: p.id, title: "secret-title")
    for n in 1...50 { task.description = "secret-body \(n)"; try store.update(task) }
    try store.move(task.id, to: .done)
    _ = refusal { try store.atomically { try store.deleteTask("x") } }
    log.error("The export failed", CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/secret-title.md"]))
    log.info("two\nlines")
    let lines = text(current).split(separator: "\n")
    check(["admin: Project LOG created", "admin: Task LOG-1 created", "admin: Task LOG-1 moved to done", "two lines"].allSatisfy { part in lines.contains { $0.hasSuffix(" INFO  \(part)") } }
        && lines.contains { $0.contains("undone") } && lines.contains { $0.contains(" ERROR The export failed: ") } && !text(current).contains("secret"), "the log has actions and errors, without the user's text")
    check(lines.filter { $0.contains("LOG-1 edited: description") }.count == 1, "typing is logged once, not on every key")

    try FileManager.default.removeItem(at: current)
    var largest = 0
    for n in 1...1000 {
        log.info("entry \(n) \(String(repeating: "x", count: 80))")
        if n % 20 == 0 { largest = max(largest, text(current).utf8.count, text(previous).utf8.count) }
    }
    let kept = (text(previous) + text(current)).split(separator: "\n").compactMap { $0.split(separator: " ").dropFirst(3).first.flatMap { Int($0) } }
    check(largest > limit / 2 && largest <= limit && kept.last == 1000 && kept == Array((kept.first ?? 0)...1000) && kept.count > 100, "a full log replaces the oldest entries and keeps the newest")
    let mode = try FileManager.default.attributesOfItem(atPath: current.path)[.posixPermissions] as? Int
    check(mode == 0o600, "only this user can read the log")

    log.error("plain")
    log.info(String(repeating: "y", count: 5000))
    check(text(current).contains(" ERROR plain\n") && text(current).split(separator: "\n").allSatisfy { $0.count < 1100 }, "long entries are cut")
    Log.disabled.info("nowhere")
    Log.disabled.flush()
    check(Log.disabled.file == nil, "a disabled log writes nothing")
    let blocked = dir.appendingPathComponent("blocked-log")
    try Data().write(to: blocked)
    let stuck = Log(directory: blocked)
    stuck.info("x")
    stuck.flush()
    check(try Data(contentsOf: blocked).isEmpty, "a log that can't be written doesn't stop the app")
}
