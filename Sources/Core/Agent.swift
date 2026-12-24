import Foundation

/// An AI worker in a project: a name, and Markdown instructions that say what it does and how.
public struct Agent: Identifiable, Equatable {
    public let id: String
    public let projectID: String
    public var name: String
    public var body: String
    public let created: Date
    public var updated: Date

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
