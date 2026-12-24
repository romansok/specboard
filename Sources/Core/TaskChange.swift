import Foundation

/// One entry in the history of a task: who changed what, and when.
public struct TaskChange: Identifiable, Equatable {
    /// The names are saved in the data file and used by the API.
    public enum Field: String, CaseIterable {
        case created, title, description, status, priority, type, labels, spec
    }

    public let id: Int
    public let taskID: String
    /// The agent's name, or `Actor.adminName`. Follows a new name, and stays after the agent is deleted.
    public let author: String
    public let field: Field
    /// Written the way the API writes them. A spec is written by its title, which stays readable after the spec is deleted.
    public let old: String?
    public let new: String?
    public let time: Date

    /// Text is saved on every key, so what one person types in a field within this time is one change.
    static let typingPause: TimeInterval = 10 * 60
    var isTyped: Bool { [.title, .description, .labels].contains(field) }
}
