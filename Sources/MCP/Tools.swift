import API
import Core
import Foundation

extension Tool {
    /// Always in the same order, so assistants can keep the list cached.
    static let all: [Tool] = [
        Tool(name: "list_projects", title: "List projects", description: "Lists all projects with their id, key and name. Start here to find the project to work in.",
             method: .read, path: ["projects"], arguments: [.optionalCaller]),
        Tool(name: "create_project", title: "Create project", description: "Creates a project, which has its own task board and specs.",
             method: .create, path: ["projects"], arguments: [
                .optionalCaller, .body("name", .text("One line."), required: true),
                .body("key", .text("1 to 6 capital English letters or digits, such as WEB. Used in task keys such as WEB-5, and can't be changed later. Chosen from the name if left out.")),
             ]),
        Tool(name: "rename_project", title: "Rename project", description: "Changes a project's name. Its key stays the same.",
             method: .update, path: ["projects", "{project}"], arguments: [.optionalCaller, .project, .body("name", .text("One line."), required: true)]),

        Tool(name: "list_tasks", title: "List tasks", description: "Lists a project's tasks in board order, without their descriptions. Use get_task to read one. The filters can be combined.",
             method: .read, path: ["projects", "{project}", "tasks"], arguments: [
                .optionalCaller, .project, .query("status", .status), .query("specId", .text("Only tasks linked to this spec.")),
                .query("owner", .text("Only tasks that this agent owns, by name, or admin for the user.")),
                .query("search", .text("Looks in the key, title, description and labels.")),
             ], leavesOut: ["id", "projectId", "specId"]),
        Tool(name: "get_task", title: "Read task", description: "Reads one task with its full description.", method: .read, path: ["tasks", "{task}"], arguments: [.optionalCaller, .task]),
        Tool(name: "create_task", title: "Create task", description: "Adds a task at the end of a column on the board. Link it with specIds to the specs it carries out.",
             method: .create, path: ["projects", "{project}", "tasks"], arguments: [.caller, .project] + taskFields(titleRequired: true, status: "todo", priority: "medium", type: "task")),
        Tool(name: "update_task", title: "Update task", description: "Changes only the fields you send. Also moves a task between columns (status) or inside a column (before). Changing the status makes you one of the task's owners.",
             method: .update, path: ["tasks", "{task}"], arguments: [.caller, .task] + taskFields(titleRequired: false) + [
                .body("before", ["type": ["string", "null"], "description": "Puts the task before this one, by id or key, in the same column. null moves it to the end of the column."]),
                .edits(of: "description"), .ifUpdatedAt("description"),
             ], replacedText: "description"),

        Tool(name: "list_comments", title: "Read comments", description: "Reads the whole conversation about a task, oldest first. Read it before you start working on a task that has comments.",
             method: .read, path: ["tasks", "{task}", "comments"], arguments: [.optionalCaller, .task], leavesOut: ["id", "taskId"]),
        Tool(name: "add_comment", title: "Add comment", description: "Adds a comment to a task, under your agent's name. Use it to report progress, ask or answer another agent, or ask the user. Comments can't be edited later.",
             method: .create, path: ["tasks", "{task}", "comments"], arguments: [
                .caller, .task, .body("body", .text("Markdown. To address someone, start with @ and the name, such as @backend-developer, or @admin for the user."), required: true),
             ]),

        Tool(name: "list_task_changes", title: "Read task log", description: "Reads the history of a task, oldest first: who changed its title, description, status or other fields, from what to what, and when.",
             method: .read, path: ["tasks", "{task}", "changes"], arguments: [
                .optionalCaller, .task,
                .init(name: "text", place: .query, schema: .choice(["short", "full"], "short cuts each value to 200 characters. Default: short."), fallback: "short"),
             ]),

        Tool(name: "list_specs", title: "List specs", description: "Lists a project's specs, newest first, without their text. Use get_spec to read one.",
             method: .read, path: ["projects", "{project}", "specs"], arguments: [
                .optionalCaller, .project, .query("status", .specStatus), .query("search", .text("Looks in the title and the text.")),
             ], leavesOut: ["projectId"]),
        Tool(name: "get_spec", title: "Read spec", description: "Reads one spec with its full Markdown text.", method: .read, path: ["specs", "{spec}"], arguments: [.optionalCaller, .spec]),
        Tool(name: "create_spec", title: "Create spec", description: "Adds a spec: a Markdown document that describes what to build. Tasks can be linked to it with specIds.",
             method: .create, path: ["projects", "{project}", "specs"], arguments: [
                .caller, .project, .body("title", .text("One line."), required: true),
                .body("body", .text("Markdown. The title is separate, so don't repeat it as a heading. If left out, the spec starts from a template.")),
                .body("status", .specStatus("Default: draft.")),
             ]),
        Tool(name: "update_spec", title: "Update spec", description: "Changes only the fields you send. To change part of the text, such as ticking a requirement, send edits. body replaces all of it.",
             method: .update, path: ["specs", "{spec}"], arguments: [
                .caller, .spec, .body("title", .text("One line.")), .body("body", .text("The full new Markdown text.")), .edits(of: "body"), .body("status", .specStatus), .ifUpdatedAt("body"),
             ], replacedText: "body"),

        Tool(name: "list_agents", title: "List agents", description: "Lists the agents that work in a project, with a one-line summary. type is project for an agent made for this project, or reusable for one shared by several projects. Use it to choose the agent that fits the work, then read it with get_agent.",
             method: .read, path: ["projects", "{project}", "agents"], arguments: [.optionalCaller, .project, .agentSearch], leavesOut: ["projectId"]),
        Tool(name: "list_reusable_agents", title: "List reusable agents", description: "Lists all reusable agents with a one-line summary, their category and the projects each is assigned to. When no agent of the project fits, look here before suggesting a new one.",
             method: .read, path: ["agents"], arguments: [.optionalCaller, .query("category", .text("Only agents in this category.")), .agentSearch],
             leavesOut: ["projectId", "type"]),
        Tool(name: "get_agent", title: "Read agent", description: "Reads one agent with its full Markdown instructions. Follow them when you work as this agent.",
             method: .read, path: ["agents", "{agent}"], arguments: [.optionalCaller, .agent]),
        Tool(name: "create_agent", title: "Create project agent", description: "Adds an agent that works only in this project. Ask the user before you create one.",
             method: .create, path: ["projects", "{project}", "agents"], arguments: [
                .optionalCaller, .project, .agentName("Unique in the project"), .agentBody,
             ]),
        Tool(name: "create_reusable_agent", title: "Create reusable agent", description: "Adds an agent that can work in several projects. It works in none until you assign it with assign_agent. Ask the user before you create one.",
             method: .create, path: ["agents"], arguments: [
                .optionalCaller, .agentName("Unique among reusable agents"),
                .body("category", .text("The kind of work it does, such as Development. Use a category from list_reusable_agents if one fits. A new name makes a new category."), required: true),
                .agentBody,
             ]),
        Tool(name: "assign_agent", title: "Assign reusable agent", description: "Lets a reusable agent work in a project too. Ask the user before you assign one. Only the user can unassign it, in the app.",
             method: .assign, path: ["projects", "{project}", "agents", "{agent}"], arguments: [.optionalCaller, .project, .agent]),
        Tool(name: "update_agent", title: "Update agent", description: "Changes only the fields you send. To change part of the instructions, send edits. body replaces all of them. A change to a reusable agent applies in every project it is assigned to, so ask the user first.",
             method: .update, path: ["agents", "{agent}"], arguments: [
                .caller, .agent, .body("name", .text("One line. Other assistants may be working under the old name.")),
                .body("category", ["type": ["string", "null"], "description": "Only for a reusable agent. Moves it to this category. null leaves it without one."]),
                .body("body", .text("The full new Markdown instructions.")), .edits(of: "body"), .ifUpdatedAt("body"),
             ], replacedText: "body"),
    ]

    private static func taskFields(titleRequired: Bool, status: String? = nil, priority: String? = nil, type: String? = nil) -> [Argument] {
        func note(_ value: String?) -> String { value.map { "Default: \($0)." } ?? "" }
        return [
            .body("title", .text("One line."), required: titleRequired),
            .body("description", .text(titleRequired ? "Markdown." : "Markdown. Replaces the whole description.")),
            .body("status", .choice(Status.allCases.map(\.rawValue), "The column. wont_do is for tasks that were dropped. \(note(status))")),
            .body("priority", .choice(Priority.allCases.map(\.apiName), note(priority))),
            .body("type", .choice(TaskType.allCases.map(\.rawValue), note(type))),
            .body("labels", ["type": "array", "items": ["type": "string"], "description": "Without commas.\(titleRequired ? "" : " Replaces the whole list.")"]),
            .body("specIds", ["type": "array", "items": ["type": "string"], "description": "The ids of specs in the same project.\(titleRequired ? "" : " Replaces the whole list, so include the ones to keep.")"]),
        ]
    }
}

private extension Tool.Argument {
    /// Sent with every tool, so it is short. The server's instructions say how to choose an agent.
    private static let callerNote = "The name of the agent you work as."
    static let caller = Self(name: "actingAs", place: .caller, schema: .text(callerNote), isRequired: true)
    static let optionalCaller = Self(name: "actingAs", place: .caller, schema: .text(callerNote + " Leave out until you have chosen one."))
    static let agent = Self(name: "agent", place: .path, schema: .text("The agent's id."), isRequired: true)
    static func agentName(_ rule: String) -> Self { .body("name", .text("One line, up to 60 characters. \(rule), and not admin."), required: true) }
    static let agentSearch = Self.query("search", .text("Looks in the name, the category and the instructions."))
    static let agentBody = Self.body("body", .text("The agent's instructions in Markdown: its role, when to use it, how it works and what it doesn't do. Put the role first, since the first line is the summary."), required: true)
    static let project = Self(name: "project", place: .path, schema: .text("The project's key, such as WEB, or its id."), isRequired: true)
    static let task = Self(name: "task", place: .path, schema: .text("The task's key, such as WEB-5, or its id."), isRequired: true)
    static let spec = Self(name: "spec", place: .path, schema: .text("The spec's id."), isRequired: true)

    static func query(_ name: String, _ schema: [String: Any]) -> Self { Self(name: name, place: .query, schema: schema) }
    static func body(_ name: String, _ schema: [String: Any], required: Bool = false) -> Self { Self(name: name, place: .body, schema: schema, isRequired: required) }
    static func edits(of field: String) -> Self {
        .body("edits", ["type": "array", "description": "Changes parts of \(field), in order, instead of sending all of it. Each find must be in it exactly once.",
                        "items": ["type": "object", "properties": ["find": ["type": "string"], "replace": ["type": "string"]], "required": ["find", "replace"], "additionalProperties": false] as [String: Any]])
    }
    static func ifUpdatedAt(_ field: String) -> Self {
        .body("ifUpdatedAt", .text("The updatedAt you got when you last read or wrote this text, not one from a list. Required with \(field). If the record changed since then, nothing is saved: read it again and merge."))
    }
}

/// JSON Schema for the kinds of values the tools take.
private extension [String: Any] {
    static func text(_ description: String) -> Self { ["type": "string", "description": description] }
    static func choice(_ values: [String], _ description: String = "") -> Self {
        let schema: Self = ["type": "string", "enum": values]
        return description.isEmpty ? schema : schema.merging(["description": description.trimmingCharacters(in: .whitespaces)]) { $1 }
    }
    static var status: Self { choice(Status.allCases.map(\.rawValue)) }
    static var specStatus: Self { specStatus("") }
    static func specStatus(_ description: String) -> Self { choice(SpecStatus.allCases.map(\.rawValue), description) }
}
