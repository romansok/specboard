import Foundation

public enum Status: String, CaseIterable, Identifiable {
    case backlog, todo, inProgress = "in_progress", done, wontDo = "wont_do"
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "To Do"
        case .inProgress: "In Progress"
        case .done: "Done"
        case .wontDo: "Won't Do"
        }
    }
    /// No more work is expected, whether it was done or dropped.
    public var isClosed: Bool { self == .done || self == .wontDo }
}

/// How far a group of tasks has come. Tasks that won't be done don't count.
public struct TaskProgress: Equatable {
    public let done: Int
    public let total: Int

    public init(of tasks: [BoardTask]) {
        done = tasks.filter { $0.status == .done }.count
        total = tasks.filter { $0.status != .wontDo }.count
    }
}

public enum Priority: Int, CaseIterable, Identifiable {
    case low = 0, medium, high, urgent
    public var id: Int { rawValue }
    public var label: String { ["Low", "Medium", "High", "Urgent"][rawValue] }
}

public extension Priority {
    /// Written out, so rewording the app's own labels can't change the API.
    var apiName: String {
        switch self {
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        case .urgent: "urgent"
        }
    }
}

public enum TaskType: String, CaseIterable, Identifiable {
    case task, feature, bug, research
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .task: "Task"
        case .feature: "Feature"
        case .bug: "Bug"
        case .research: "Research"
        }
    }
}

public enum SpecStatus: String, CaseIterable, Identifiable {
    case draft, ready, implemented
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .draft: "Draft"
        case .ready: "Ready"
        case .implemented: "Implemented"
        }
    }
}

public struct Project: Identifiable, Equatable {
    public let id: String
    public var name: String
    public var key: String
    public var nextNumber: Int

    /// Keys are 1 to 6 capital English letters or digits. Drops everything else.
    public static func normalizedKey(_ text: String) -> String {
        String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
    }
}

/// A task on the board. Not called `Task`, which is Swift's own name for concurrent work.
public struct BoardTask: Identifiable, Equatable {
    public let id: String
    public let projectID: String
    public let number: Int
    public var title: String
    public var description: String
    public var status: Status
    public var priority: Priority
    public var type: TaskType
    public var labels: [String]
    /// The specs the task carries out, in the order they were linked.
    public var specIDs: [String]
    public var position: Int
    /// Everyone who changed the task's status, in the order they first did.
    public var owners: [Actor]
    public let created: Date
    public var updated: Date

    /// The labels as one line of text, the way they are typed and saved.
    public var labelText: String { labels.joined(separator: ", ") }

    public static func labels(from text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// One message in the conversation about a task.
public struct Comment: Identifiable, Equatable {
    public let id: String
    public let taskID: String
    /// The agent's name, or `Actor.adminName`. Follows a new name, and stays after the agent is deleted.
    public let author: String
    /// Markdown.
    public let body: String
    public let created: Date
}

public struct Spec: Identifiable, Equatable {
    public let id: String
    public let projectID: String
    public var title: String
    public var body: String
    public var status: SpecStatus
    public let created: Date
    public var updated: Date

    public static let template = """
    ## Goal
    What problem does this solve, and for whom?

    ## Requirements
    - [ ] First requirement

    ## Out of scope
    - What this version won't do

    ## Plan
    How will it work? Steps, parts and dependencies.

    ## Success criteria
    How will we know the goal was reached?

    ## Open questions
    - First question
    """
}
