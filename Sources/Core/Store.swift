import Combine
import Foundation

/// Why a change was refused. Failures of the database itself are thrown as `DatabaseError`.
public enum StoreError: LocalizedError, Equatable {
    case notFound(String)
    case invalid(String)
    case conflict(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let what): "The \(what) no longer exists."
        case .invalid(let message), .conflict(let message): message
        }
    }
}

/// Single source of truth, and the only place that changes data, so the rules here hold for every caller.
/// The rules for tasks, specs and agents are in the `Store+` files.
/// Every change is saved before it shows in memory; a change that throws leaves both as they were.
@MainActor
public final class Store: ObservableObject {
    @Published public internal(set) var projects: [Project] = []
    @Published public internal(set) var tasks: [BoardTask] = []
    @Published public internal(set) var specs: [Spec] = []
    @Published public internal(set) var agents: [Agent] = []
    @Published public internal(set) var comments: [Comment] = []

    public let fileURL: URL
    let records: Records
    private let log: Log
    /// Who the current change belongs to. Everything done in the app itself is the admin's.
    private(set) var actor = Actor.admin
    /// Kept from when the work began, since an agent can rename or delete itself.
    private var actorName = Actor.adminName
    private var lastLoggedEdit: (actor: Actor, entry: String, time: Date)?

    public init(directory: URL, log: Log = .disabled) throws {
        self.log = log
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("specboard.sqlite")
        records = try Records(file: fileURL)
        try reload()
        log.info("Data opened: \(projects.count) projects, \(tasks.count) tasks, \(specs.count) specs, \(agents.count) agents")
    }

    func reload() throws {
        projects = try records.projects()
        specs = try records.specs()
        agents = try records.agents()
        comments = try records.comments()
        tasks = try records.tasks()
    }

    /// Makes several changes as one: if any of them throws, none is kept.
    public func atomically(_ work: () throws -> Void) throws {
        do { try records.transaction(work) } catch {
            log.info("Grouped changes were undone", error)
            try reload()
            throw error
        }
    }

    /// Makes changes in someone's name: they are logged under it, and it becomes an owner of tasks it moves.
    public func acting<T>(as new: Actor, _ work: () throws -> T) rethrows -> T {
        let previous = (actor, actorName)
        (actor, actorName) = (new, name(of: new))
        defer { (actor, actorName) = previous }
        return try work()
    }

    public func name(of actor: Actor) -> String {
        if case .agent(let id) = actor { agent(id)?.name ?? "?" } else { Actor.adminName }
    }

    public func backup(to url: URL) throws {
        try records.backup(to: url)
        log.info("Data backed up")
    }

    // MARK: Rules shared by all records

    func index<T: Identifiable>(of id: String, in list: [T], _ what: String) throws -> Int where T.ID == String {
        guard let i = list.firstIndex(where: { $0.id == id }) else { throw StoreError.notFound(what) }
        return i
    }

    func checkOneLine(_ title: String) throws {
        guard !title.contains(where: \.isNewline) else { throw StoreError.invalid("A name or title must be one line.") }
    }

    func requiredTitle(_ text: String, _ message: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.invalid(message) }
        try checkOneLine(trimmed)
        return trimmed
    }

    /// The current time in whole milliseconds, always later than the previous change,
    /// so comparing times tells whether a record was edited.
    func now(after previous: Date? = nil) -> Date {
        func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
        return Date(timeIntervalSince1970: max(ms(Date()), previous.map { ms($0) + 1 } ?? 0) / 1000)
    }

    func logChange(_ entry: String) {
        let who = if case .agent = actor { "agent \"\(actorName)\"" } else { actorName }
        log.info("\(who): \(entry)")
    }

    /// Text is saved on every keystroke, so repeated edits of the same fields are logged once a minute.
    func logEdit(_ record: String, _ changes: [(String, Bool)]) {
        let entry = "\(record) edited: \(changes.filter(\.1).map(\.0).joined(separator: ", "))"
        if let last = lastLoggedEdit, (last.actor, last.entry) == (actor, entry), abs(last.time.timeIntervalSinceNow) < 60 { return }
        lastLoggedEdit = (actor, entry, Date())
        logChange(entry)
    }

    // MARK: Projects

    public func project(_ id: String?) -> Project? { projects.first { $0.id == id } }

    /// A free key based on the name, such as WEB, or WEB2 when WEB is taken.
    public func suggestedKey(for name: String) -> String {
        let words = name.uppercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let initials = words.count > 1 ? String(words.prefix(4).compactMap(\.first)) : String(words.first?.prefix(4) ?? "")
        let base = initials.isEmpty ? "PRJ" : initials
        if isKeyAvailable(base) { return base }
        return (2...).lazy.map { "\(base.prefix(6 - String($0).count))\($0)" }.first(where: isKeyAvailable)!
    }

    public func isKeyAvailable(_ key: String) -> Bool { !projects.contains { $0.key == key } }

    @discardableResult
    public func addProject(name: String, key: String) throws -> Project {
        let name = try requiredTitle(name, "A project needs a name.")
        guard !key.isEmpty, key == Project.normalizedKey(key) else {
            throw StoreError.invalid("A project key is 1 to 6 capital English letters or digits, such as WEB.")
        }
        guard isKeyAvailable(key) else { throw StoreError.conflict("The key \(key) is already in use.") }
        let project = Project(id: UUID().uuidString, name: name, key: key, nextNumber: 1)
        try records.insert(project)
        projects.append(project)
        logChange("Project \(key) created")
        return project
    }

    public func renameProject(_ id: String, to name: String) throws {
        let i = try index(of: id, in: projects, "project")
        var project = projects[i]
        project.name = try requiredTitle(name, "A project needs a name.")
        try records.update(project)
        projects[i] = project
        logChange("Project \(project.key) renamed")
    }

    public func deleteProject(_ id: String) throws {
        let key = projects[try index(of: id, in: projects, "project")].key
        try records.deleteProject(id)
        try reload()
        logChange("Project \(key) deleted with its tasks, specs and project agents")
    }
}

extension String {
    /// An empty search matches everything.
    func matches(search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || localizedCaseInsensitiveContains(query)
    }
}
