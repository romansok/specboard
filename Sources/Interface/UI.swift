import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

/// What is on screen: the open project, tab, task, spec and agent, and any error to show.
@MainActor
final class UI: ObservableObject {
    enum Tab: Hashable { case board, specs, agents }
    enum TaskSection: Hashable { case details, comments, log }
    enum Sheet: Identifiable {
        case newProject, renameProject(Project), newTask(Status, specID: String?), importSpecs([URL], projectID: String)
        case newAgent, renameAgent(Agent), projectInstructions
        var id: String {
            switch self {
            case .newProject: "new-project"
            case .renameProject(let p): p.id
            case .newTask: "new-task"
            case .importSpecs: "import"
            case .newAgent: "new-agent"
            case .renameAgent(let agent): agent.id
            case .projectInstructions: "instructions"
            }
        }
    }
    @Published var projectID: String? {
        didSet {
            guard projectID != oldValue else { return }
            defaults.set(projectID, forKey: "project")
            taskID = nil; specID = nil; agentID = nil; search = ""
        }
    }
    @Published var tab = Tab.board
    @Published var taskID: String?
    @Published var specID: String?
    @Published var agentID: String?
    @Published var search = ""
    @Published var taskSection = TaskSection.details
    /// Comments that were started and not sent, by task, so opening another task doesn't lose them.
    @Published var commentDrafts: [String: String] = [:]
    @Published var sheet: Sheet?
    @Published var errorMessage: String?
    let log: Log
    private let defaults: UserDefaults

    init(log: Log, defaults: UserDefaults = .standard) {
        self.log = log
        self.defaults = defaults
        projectID = defaults.string(forKey: "project")
    }

    /// Makes a change the user asked for. A failure is shown instead of being swallowed.
    @discardableResult
    func attempt<T>(failure: String = "Your last change was not saved", _ work: () throws -> T) -> T? {
        do { return try work() } catch {
            errorMessage = "\(failure): \(error.localizedDescription)"
            log.error(failure, error)
            return nil
        }
    }

    /// Connects a control to one field of a record. Every edit is saved right away.
    func field<Record, Value>(_ path: WritableKeyPath<Record, Value>, of shown: Record, current: @escaping () -> Record?,
                              save: @escaping (Record) throws -> Void) -> Binding<Value> {
        Binding(get: { (current() ?? shown)[keyPath: path] }, set: { value in
            guard var record = current() else { return }
            record[keyPath: path] = value
            self.attempt { try save(record) }
        })
    }

    func show(_ task: BoardTask) {
        (projectID, search, taskID, tab) = (task.projectID, "", task.id, .board)
    }

    func show(_ spec: Spec) {
        (projectID, search, specID, tab) = (spec.projectID, "", spec.id, .specs)
    }

    func show(_ agent: Agent) {
        (projectID, search, agentID, tab) = (agent.projectID, "", agent.id, .agents)
    }

    func addComment(to task: BoardTask, in store: Store) {
        guard let text = commentDrafts[task.id] else { return }
        if attempt({ try store.addComment(to: task.id, body: text) }) != nil { commentDrafts[task.id] = nil }
    }

    func addSpec(to projectID: String, in store: Store) {
        if let spec = attempt({ try store.addSpec(projectID: projectID) }) { show(spec) }
    }

    /// Opens the first project when the current one is gone, or none was chosen yet.
    func keepValidProject(in store: Store) {
        if store.project(projectID) == nil { projectID = store.projects.first?.id }
    }

    /// Moves a dragged task to a column, before another task or at the end. False when the drop does nothing.
    func drop(_ ids: [String], on status: Status, before target: BoardTask? = nil, in store: Store) -> Bool {
        guard let id = ids.first, id != target?.id, store.task(id) != nil else { return false }
        return attempt { try store.move(id, to: status, before: target?.id) } != nil
    }

    /// Asks for files or folders, then opens the import window for review.
    func chooseSpecs(for projectID: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        panel.message = "Choose Markdown files, or a folder to import every .md file inside it."
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        sheet = .importSpecs(panel.urls, projectID: projectID)
    }
}

