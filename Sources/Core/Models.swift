import Foundation

public enum Status: String, CaseIterable, Identifiable {
    case backlog, todo, inProgress = "in_progress", done
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .backlog: "Backlog"
        case .todo: "To Do"
        case .inProgress: "In Progress"
        case .done: "Done"
        }
    }
}

public enum Priority: Int, CaseIterable, Identifiable {
    case low = 0, medium, high, urgent
    public var id: Int { rawValue }
    public var label: String { ["Low", "Medium", "High", "Urgent"][rawValue] }
}

public enum Kind: String, CaseIterable, Identifiable {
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

public struct Item: Identifiable, Equatable {
    public let id: String
    public let projectID: String
    public let number: Int
    public var title: String
    public var body: String
    public var status: Status
    public var priority: Priority
    public var kind: Kind
    public var labels: String          // comma separated
    public var specID: String?
    public var position: Int
    public let created: Date
    public var updated: Date

    public var labelList: [String] {
        labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

public struct Spec: Identifiable, Equatable {
    public let id: String
    public let projectID: String
    public var title: String
    public var body: String
    public var status: SpecStatus
    public let created: Date
    public var updated: Date

    /// The spec as a Markdown file, with its title as the first heading.
    public var markdown: String { "# \(title)\n\n\(body)\n" }

    public static let template = """
    ## מטרה
    איזו בעיה זה פותר, ועבור מי?

    ## דרישות
    - [ ] דרישה ראשונה

    ## מחוץ לתחום
    - מה לא נעשה בגרסה הזו

    ## תכנון
    איך זה יעבוד? שלבים, מרכיבים ותלויות.

    ## מדדי הצלחה
    איך נדע שהגענו למטרה?

    ## שאלות פתוחות
    - שאלה ראשונה
    """
}
