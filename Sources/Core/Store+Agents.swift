import Foundation

/// Agents and the names they are known by.
extension Store {
    public func agent(_ id: String?) -> Agent? { agents.first { $0.id == id } }

    /// The agents of a project, oldest first. A search looks in the name and the instructions.
    public func agents(in projectID: String, matching search: String = "") -> [Agent] {
        agents.filter { $0.projectID == projectID && "\($0.name) \($0.body)".matches(search: search) }
    }

    /// Agents are known by name, so a name has to point to one agent in the project, whatever its capital letters.
    public func agent(named name: String, in projectID: String) -> Agent? {
        agents.first { $0.projectID == projectID && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func validAgentName(_ text: String, in projectID: String, except id: String? = nil) throws -> String {
        let name = try requiredTitle(text, "An agent needs a name.")
        guard name.count <= 60 else { throw StoreError.invalid("An agent's name can have up to 60 characters.") }
        guard name.caseInsensitiveCompare(Actor.adminName) != .orderedSame else {
            throw StoreError.invalid("The name \(Actor.adminName) belongs to the person using the app.")
        }
        if let taken = agent(named: name, in: projectID), taken.id != id {
            throw StoreError.conflict("This project already has an agent named \(taken.name).")
        }
        return name
    }

    @discardableResult
    public func addAgent(projectID: String, name: String, body: String = Agent.template) throws -> Agent {
        _ = try index(of: projectID, in: projects, "project")
        let name = try validAgentName(name, in: projectID), now = now()
        let agent = Agent(id: UUID().uuidString, projectID: projectID, name: name, body: body, created: now, updated: now)
        try records.insert(agent)
        agents.append(agent)
        logChange("Agent \"\(name)\" created")
        return agent
    }

    public func update(_ changed: Agent) throws {
        let i = try index(of: changed.id, in: agents, "agent")
        let old = agents[i]
        guard changed != old else { return }
        var agent = changed
        if agent.name != old.name { agent.name = try validAgentName(agent.name, in: agent.projectID, except: agent.id) }
        agent.updated = now(after: agent.updated)
        var comments = comments
        try records.transaction {
            try records.update(agent)
            if agent.name != old.name { comments = try records.comments() }    // They show the new name.
        }
        self.comments = comments
        if agent.name != old.name {
            logChange("Agent \"\(old.name)\" renamed to \"\(agent.name)\"")
        }
        agents[i] = agent
        if agent.body != old.body { logEdit("Agent \"\(agent.name)\"", [("text", true)]) }
    }

    /// The agent also stops being an owner of tasks.
    public func deleteAgent(_ id: String) throws {
        let name = agents[try index(of: id, in: agents, "agent")].name
        try records.deleteAgent(id)
        try reload()
        logChange("Agent \"\(name)\" deleted")
    }
}
