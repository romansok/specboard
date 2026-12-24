import API
import Core
import Foundation

extension Tool {
    /// Always in the same order, so assistants can keep the list cached.
    static let all: [Tool] = [
        Tool(name: "list_projects", title: "List projects", description: "Lists all projects with their id, key and name. Start here to find the project to work in.",
             method: .read, path: ["projects"]),
        Tool(name: "create_project", title: "Create project", description: "Creates a project, which has its own task board and specs.",
             method: .create, path: ["projects"], arguments: [
                .body("name", .text("One line."), required: true),
                .body("key", .text("1 to 6 capital English letters or digits, such as WEB. Used in task keys such as WEB-5, and can't be changed later. Chosen from the name if left out.")),
             ]),
        Tool(name: "rename_project", title: "Rename project", description: "Changes a project's name. Its key stays the same.",
             method: .update, path: ["projects", "{project}"], arguments: [.project, .body("name", .text("One line."), required: true)]),

        Tool(name: "list_tasks", title: "List tasks", description: "Lists a project's tasks in board order, with all their fields. The filters can be combined.",
             method: .read, path: ["projects", "{project}", "tasks"], arguments: [
                .project, .query("status", .status), .query("specId", .text("Only tasks linked to this spec.")),
                .query("search", .text("Looks in the key, title, description and labels.")),
             ]),
        Tool(name: "get_task", title: "Read task", description: "Reads one task.", method: .read, path: ["tasks", "{task}"], arguments: [.task]),
        Tool(name: "create_task", title: "Create task", description: "Adds a task at the end of a column on the board.",
             method: .create, path: ["projects", "{project}", "tasks"], arguments: [.project] + taskFields(titleRequired: true, status: "todo", priority: "medium", type: "task")),
        Tool(name: "update_task", title: "Update task", description: "Changes only the fields you send. Also moves a task between columns (status) or inside a column (before).",
             method: .update, path: ["tasks", "{task}"], arguments: [.task] + taskFields(titleRequired: false) + [
                .body("before", ["type": ["string", "null"], "description": "Puts the task before this one, by id or key, in the same column. null moves it to the end of the column."]),
                .ifUpdatedAt("description"),
             ], replacedText: "description"),

        Tool(name: "list_specs", title: "List specs", description: "Lists a project's specs, newest first, without their text. Use get_spec to read one.",
             method: .read, path: ["projects", "{project}", "specs"], arguments: [
                .project, .query("status", .specStatus), .query("search", .text("Looks in the title and the text.")),
             ]),
        Tool(name: "get_spec", title: "Read spec", description: "Reads one spec with its full Markdown text.", method: .read, path: ["specs", "{spec}"], arguments: [.spec]),
        Tool(name: "create_spec", title: "Create spec", description: "Adds a spec: a Markdown document that describes what to build. Tasks can be linked to it with specId.",
             method: .create, path: ["projects", "{project}", "specs"], arguments: [
                .project, .body("title", .text("One line."), required: true),
                .body("body", .text("Markdown. The title is separate, so don't repeat it as a heading. If left out, the spec starts from a template in Hebrew.")),
                .body("status", .specStatus("Default: draft.")),
             ]),
        Tool(name: "update_spec", title: "Update spec", description: "Changes only the fields you send. body replaces the whole text, so read the spec first and send all of it back with your changes.",
             method: .update, path: ["specs", "{spec}"], arguments: [
                .spec, .body("title", .text("One line.")), .body("body", .text("The full new Markdown text.")), .body("status", .specStatus), .ifUpdatedAt("body"),
             ], replacedText: "body"),
    ]

    private static func taskFields(titleRequired: Bool, status: String? = nil, priority: String? = nil, type: String? = nil) -> [Argument] {
        func note(_ value: String?) -> String { value.map { "Default: \($0)." } ?? "" }
        return [
            .body("title", .text("One line."), required: titleRequired),
            .body("description", .text(titleRequired ? "Free text." : "Free text. Replaces the whole description.")),
            .body("status", .choice(Status.allCases.map(\.rawValue), "The column. wont_do is for tasks that were dropped. \(note(status))")),
            .body("priority", .choice(Priority.allCases.map(\.apiName), note(priority))),
            .body("type", .choice(TaskType.allCases.map(\.rawValue), note(type))),
            .body("labels", ["type": "array", "items": ["type": "string"], "description": "Without commas.\(titleRequired ? "" : " Replaces the whole list.")"]),
            .body("specId", ["type": ["string", "null"], "description": "The id of a spec in the same project.\(titleRequired ? "" : " null removes the link.")"]),
        ]
    }
}

private extension Tool.Argument {
    static let project = Self(name: "project", place: .path, schema: .text("The project's key, such as WEB, or its id."), isRequired: true)
    static let task = Self(name: "task", place: .path, schema: .text("The task's key, such as WEB-5, or its id."), isRequired: true)
    static let spec = Self(name: "spec", place: .path, schema: .text("The spec's id."), isRequired: true)

    static func query(_ name: String, _ schema: [String: Any]) -> Self { Self(name: name, place: .query, schema: schema) }
    static func body(_ name: String, _ schema: [String: Any], required: Bool = false) -> Self { Self(name: name, place: .body, schema: schema, isRequired: required) }
    static func ifUpdatedAt(_ field: String) -> Self {
        .body("ifUpdatedAt", .text("The updatedAt you got when you last read the record. Required with \(field). If the record changed since then, nothing is saved: read it again and merge."))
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
