import Foundation

/// An AI worker: a name, and Markdown instructions that say what it does and how.
public struct Agent: Identifiable, Equatable {
    /// Where an agent works, which makes it one of two types.
    public enum Scope: Equatable {
        /// A project agent: made for one project, and deleted with it.
        case project(String)
        /// A reusable agent: works in every project it is assigned to, with the same instructions. It can be in none.
        case reusable(in: [String])

        public var isReusable: Bool { if case .reusable = self { true } else { false } }

        /// The project it belongs to. Nil for a reusable agent.
        public var ownProjectID: String? { if case .project(let id) = self { id } else { nil } }

        /// Everywhere it works.
        public var projectIDs: [String] {
            switch self {
            case .project(let id): [id]
            case .reusable(let ids): ids
            }
        }
    }

    public let id: String
    public internal(set) var scope: Scope
    public var name: String
    public var body: String
    public let created: Date
    public var updated: Date

    /// Agents are known by name, whatever its capital letters.
    public func isNamed(_ name: String) -> Bool { self.name.caseInsensitiveCompare(name) == .orderedSame }

    /// Looks in the name and the instructions.
    public func matches(search: String) -> Bool { "\(name) \(body)".matches(search: search) }

    /// The first line of text in the instructions, for choosing an agent without reading everything.
    public var summary: String {
        let line = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") && $0 != "---" }
        return String((line ?? "").prefix(200))
    }

    public static let template = """
    ## תפקיד
    מה הסוכן עושה?

    ## מתי להשתמש בו
    - סוג המשימות שמתאים לו

    ## איך הוא עובד
    1. שלב ראשון

    ## גבולות
    - מה הוא לא עושה
    """
}

/// Who makes a change: the person using the app, or one of the agents.
public enum Actor: Hashable {
    case admin, agent(String)

    /// Nil for the admin, who has no record.
    var agentID: String? { if case .agent(let id) = self { id } else { nil } }

    /// How the person using the app is called. No agent can have this name.
    public static let adminName = "admin"
}

/// A record that can be saved as a Markdown file, with its title as the first heading.
public protocol MarkdownDocument {
    var heading: String { get }
    var body: String { get }
}

public extension MarkdownDocument {
    var markdown: String { "# \(heading)\n\n\(body)\n" }

    /// A name for the Markdown file. A slash would make it a folder.
    var fileName: String { heading.replacingOccurrences(of: "/", with: "-") + ".md" }
}

extension Spec: MarkdownDocument { public var heading: String { title } }
extension Agent: MarkdownDocument { public var heading: String { name } }
