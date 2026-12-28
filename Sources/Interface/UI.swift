import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

/// What is on screen: the open project or reusable agent, the tab, task, spec and agent in the project, and any error to show.
@MainActor
final class UI: ObservableObject {
    /// What the sidebar opens.
    enum Place: Hashable { case project(String), reusableAgent(String) }
    enum Tab: Hashable { case board, specs, agents }
    enum TaskSection: Hashable { case details, comments, log }
    enum Sheet: Identifiable {
        case newProject, renameProject(Project), newTask(Status, specID: String?), importSpecs([URL], projectID: String)
        case agent(AgentForm.Purpose), category(CategoryForm.Purpose), projectInstructions
        var id: String {
            switch self {
            case .newProject: "new-project"
            case .renameProject(let p): p.id
            case .newTask: "new-task"
            case .importSpecs: "import"
            case .agent(let purpose): purpose.id
            case .category(let purpose): purpose.id
            case .projectInstructions: "instructions"
            }
        }
    }
    @Published var place: Place? {
        didSet {
            guard place != oldValue else { return }
            if let projectID { defaults.set(projectID, forKey: "project") }
            taskID = nil; specID = nil; agentID = nil; search = ""
        }
    }
    /// The open project. Nil while a reusable agent is open.
    var projectID: String? {
        get { if case .project(let id) = place { id } else { nil } }
        set { place = newValue.map(Place.project) }
    }
    @Published var tab = Tab.board
    @Published var taskID: String? { didSet { if taskID == nil { isTaskFull = false } } }
    /// The open task takes the place of the board.
    @Published var isTaskFull = false
    /// Chosen by the user at the normal text size, and kept between launches.
    @Published var taskWidth: CGFloat { didSet { defaults.set(Double(taskWidth), forKey: "taskWidth") } }
    @Published var specID: String?
    @Published var agentID: String?
    @Published var search = ""
    @Published var taskSection = TaskSection.details
    /// Comments that were started and not sent, by task, so opening another task doesn't lose them.
    @Published var commentDrafts: [String: String] = [:]
    /// Categories of agents that are closed in the sidebar. The agents without one are under an empty name.
    @Published private var closedCategories: Set<String> { didSet { defaults.set(closedCategories.sorted(), forKey: "closedCategories") } }
    @Published var sheet: Sheet?
    @Published var errorMessage: String?
    let log: Log
    private let defaults: UserDefaults

    init(log: Log, defaults: UserDefaults = .standard) {
        self.log = log
        self.defaults = defaults
        closedCategories = Set(defaults.stringArray(forKey: "closedCategories") ?? [])
        taskWidth = (defaults.object(forKey: "taskWidth") as? Double).map { CGFloat($0) } ?? TaskPane.normalWidth
        place = lastProject
    }

    private var lastProject: Place? { defaults.string(forKey: "project").map(Place.project) }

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

    /// Whether a task is linked to a spec. Changing it keeps the task's other links.
    func isLinked(_ task: BoardTask, to spec: Spec, in store: Store) -> Binding<Bool> {
        let links = field(\.specIDs, of: task, current: { store.task(task.id) }, save: store.update)
        return Binding(get: { links.wrappedValue.contains(spec.id) }, set: { linked in
            links.wrappedValue = links.wrappedValue.filter { $0 != spec.id } + (linked ? [spec.id] : [])
        })
    }

    func show(_ task: BoardTask) {
        (projectID, search, taskID, tab) = (task.projectID, "", task.id, .board)
    }

    func show(_ spec: Spec) {
        (projectID, search, specID, tab) = (spec.projectID, "", spec.id, .specs)
    }

    func show(_ agent: Agent) {
        switch agent.scope {
        case .project(let id): (projectID, search, agentID, tab) = (id, "", agent.id, .agents)
        case .reusable:
            isExpanded(agent.category).wrappedValue = true
            place = .reusableAgent(agent.id)
        }
    }

    func isExpanded(_ category: String?) -> Binding<Bool> {
        let name = category ?? ""
        return Binding(get: { !self.closedCategories.contains(name) }, set: { open in
            if open { self.closedCategories.remove(name) } else { self.closedCategories.insert(name) }
        })
    }

    func addComment(to task: BoardTask, in store: Store) {
        guard let text = commentDrafts[task.id] else { return }
        if attempt({ try store.addComment(to: task.id, body: text) }) != nil { commentDrafts[task.id] = nil }
    }

    func addSpec(to projectID: String, in store: Store) {
        if let spec = attempt({ try store.addSpec(projectID: projectID) }) { show(spec) }
    }

    /// Opens the last project, or the first one, when what was open is gone or nothing was chosen yet.
    func keepValidPlace(in store: Store) {
        func exists(_ place: Place?) -> Bool {
            switch place {
            case .project(let id): store.project(id) != nil
            case .reusableAgent(let id): store.agent(id)?.scope.isReusable == true
            case nil: false
            }
        }
        if !exists(place) { place = exists(lastProject) ? lastProject : store.projects.first.map { .project($0.id) } }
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

