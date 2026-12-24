import Foundation

/// Specs, written in the app or imported from files.
extension Store {
    public func spec(_ id: String?) -> Spec? { specs.first { $0.id == id } }

    /// The specs of a project, newest first. A search looks in the title and the text.
    public func specs(in projectID: String, matching search: String = "") -> [Spec] {
        specs.filter { $0.projectID == projectID && "\($0.title) \($0.body)".matches(search: search) }
    }

    @discardableResult
    public func addSpec(projectID: String, title: String = "Untitled spec", body: String = Spec.template,
                        status: SpecStatus = .draft) throws -> Spec {
        _ = try index(of: projectID, in: projects, "project")
        let title = try requiredTitle(title, "A spec needs a title.")
        let now = now()
        let spec = Spec(id: UUID().uuidString, projectID: projectID, title: title, body: body, status: status,
                        created: now, updated: now)
        try records.insert(spec)
        specs.insert(spec, at: 0)
        logChange("Spec \(spec.id) created")
        return spec
    }

    /// Adds all the files or, if anything fails, none of them. Returns the new specs in the given order.
    public func importSpecs(_ files: [SpecImport.File], into projectID: String) throws -> [Spec] {
        let project = projects[try index(of: projectID, in: projects, "project")]
        let now = now()
        // Specs are listed newest first, so later files get slightly earlier times to keep the order.
        let new = files.enumerated().compactMap { n, file in
            file.body.map {
                Spec(id: UUID().uuidString, projectID: projectID, title: file.title, body: $0, status: .draft,
                     created: now.addingTimeInterval(-Double(n) / 1000), updated: now)
            }
        }
        try records.transaction { try new.forEach(records.insert) }
        specs.insert(contentsOf: new, at: 0)
        logChange("\(new.count) specs imported into \(project.key)")
        return new
    }

    /// An empty title is accepted, because the app saves while the user is still typing.
    public func update(_ changed: Spec) throws {
        let i = try index(of: changed.id, in: specs, "spec")
        let old = specs[i]
        guard changed != old else { return }
        if changed.title != old.title { try checkOneLine(changed.title) }
        var spec = changed
        spec.updated = now(after: spec.updated)
        try records.update(spec)
        specs[i] = spec
        logEdit("Spec \(spec.id)", [("title", old.title != spec.title), ("text", old.body != spec.body), ("status", old.status != spec.status)])
    }

    /// Linked tasks are kept and only lose the link.
    public func deleteSpec(_ id: String) throws {
        let title = specs[try index(of: id, in: specs, "spec")].title
        try records.transaction {
            for task in tasks(linkedTo: id) { try recordChange(of: task.id, .spec, from: title, to: nil, at: now()) }
            try records.deleteSpec(id)
        }
        try reload()
        logChange("Spec \(id) deleted")
    }
}
