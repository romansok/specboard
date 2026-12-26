import Foundation

/// Agents and the names they are known by.
extension Store {
    public func agent(_ id: String?) -> Agent? { agents.first { $0.id == id } }

    /// The agents that work in a project, its own before the reusable ones, each type oldest first.
    public func agents(in projectID: String, matching search: String = "") -> [Agent] {
        let found = agents.filter { $0.scope.projectIDs.contains(projectID) && $0.matches(search: search) }
        return found.filter { !$0.scope.isReusable } + found.filter(\.scope.isReusable)
    }

    public var reusableAgents: [Agent] { agents.filter(\.scope.isReusable) }

    /// From A to Z.
    public var agentCategoryNames: [String] { reusableAgents.byCategory.compactMap(\.name) }

    private func validAgentName(_ text: String, for scope: Agent.Scope, except id: String? = nil) throws -> String {
        let name = try requiredTitle(text, "An agent needs a name.")
        guard name.count <= 60 else { throw StoreError.invalid("An agent's name can have up to 60 characters.") }
        guard name.caseInsensitiveCompare(Actor.adminName) != .orderedSame else {
            throw StoreError.invalid("The name \(Actor.adminName) belongs to the person using the app.")
        }
        try checkAgentNameIsFree(name, for: scope, except: id)
        return name
    }

    /// In a project, a name has to point to one agent of either type. Reusable agents can't share a name even in different projects.
    private func checkAgentNameIsFree(_ name: String, for scope: Agent.Scope, except id: String?) throws {
        for other in agents where other.id != id && other.isNamed(name) {
            if scope.isReusable, other.scope.isReusable {
                throw StoreError.conflict("There is already a reusable agent named \(other.name).")
            }
            if let shared = project(scope.projectIDs.first(where: other.scope.projectIDs.contains)) {
                throw StoreError.conflict("The project \(shared.key) already has an agent named \(other.name).")
            }
        }
    }

    @discardableResult
    public func addAgent(projectID: String, name: String, body: String = Agent.template) throws -> Agent {
        _ = try index(of: projectID, in: projects, "project")
        return try addAgent(.project(projectID), name, body)
    }

    /// It works nowhere until it is assigned to a project.
    @discardableResult
    public func addReusableAgent(name: String, category: String? = nil, body: String = Agent.template) throws -> Agent {
        try addAgent(.reusable(in: []), category: try category.map { try validCategory($0) }, name, body)
    }

    private func addAgent(_ scope: Agent.Scope, category: String? = nil, _ name: String, _ body: String) throws -> Agent {
        let name = try validAgentName(name, for: scope), now = now()
        let agent = Agent(id: UUID().uuidString, scope: scope, category: category, name: name, body: body, created: now, updated: now)
        try records.insert(agent)
        agents.append(agent)
        logChange("\(scope.isReusable ? "Reusable agent" : "Agent") \"\(name)\" created")
        return agent
    }

    // Where an agent works and its category aren't edits of its text, so changing them can't get in the way of someone editing it.

    /// Moves reusable agents to a category, or to none. Moving all the agents of a category renames it.
    public func setCategory(_ category: String?, of ids: [String]) throws {
        let places = try ids.map { try index(of: $0, in: agents, "agent") }
        if let own = places.first(where: { !agents[$0].scope.isReusable }) {
            throw StoreError.invalid("\(agents[own].name) belongs to one project. Only reusable agents have a category.")
        }
        let category = try category.map { try validCategory($0, except: ids) }
        let changed = places.filter { agents[$0].category != category }
        try records.transaction { for i in changed { try records.setCategory(category, of: agents[i].id) } }
        for i in changed {
            agents[i].category = category
            logChange("Agent \"\(agents[i].name)\" \(category.map { "moved to the category \"\($0)\"" } ?? "removed from its category")")
        }
    }

    /// Returns the name the way other agents already have it, so capital letters don't split a category in two.
    private func validCategory(_ text: String, except ids: [String] = []) throws -> String {
        let name = try requiredTitle(text, "A category needs a name.")
        guard name.count <= 60 else { throw StoreError.invalid("A category's name can have up to 60 characters.") }
        return agents.first { !ids.contains($0.id) && $0.isIn(category: name) }?.category ?? name
    }

    /// Lets a reusable agent work in a project.
    public func assignAgent(_ id: String, to projectID: String) throws {
        let project = projects[try index(of: projectID, in: projects, "project")]
        let (i, assigned) = try assignments(of: id)
        guard !assigned.contains(projectID) else { return }
        try checkAgentNameIsFree(agents[i].name, for: .reusable(in: [projectID]), except: id)
        try records.assignAgent(id, to: projectID)
        agents[i].scope = .reusable(in: assigned + [projectID])
        logChange("Agent \"\(agents[i].name)\" assigned to \(project.key)")
    }

    /// What the agent did in the project stays under its name, including the tasks it owns.
    public func unassignAgent(_ id: String, from projectID: String) throws {
        let project = projects[try index(of: projectID, in: projects, "project")]
        let (i, assigned) = try assignments(of: id)
        guard assigned.contains(projectID) else { return }
        try records.unassignAgent(id, from: projectID)
        agents[i].scope = .reusable(in: assigned.filter { $0 != projectID })
        logChange("Agent \"\(agents[i].name)\" unassigned from \(project.key)")
    }

    private func assignments(of id: String) throws -> (index: Int, projectIDs: [String]) {
        let i = try index(of: id, in: agents, "agent")
        guard case .reusable(let projectIDs) = agents[i].scope else {
            throw StoreError.invalid("\(agents[i].name) belongs to one project. Only reusable agents can be assigned.")
        }
        return (i, projectIDs)
    }

    /// Turns a project agent into a reusable one. It keeps working in its project, with everything it did there.
    public func makeAgentReusable(_ id: String) throws {
        let i = try index(of: id, in: agents, "agent")
        guard case .project(let projectID) = agents[i].scope else { return }
        let scope = Agent.Scope.reusable(in: [projectID])
        try checkAgentNameIsFree(agents[i].name, for: scope, except: id)
        try records.transaction {
            try records.makeAgentReusable(id)
            try records.assignAgent(id, to: projectID)
        }
        agents[i].scope = scope
        logChange("Agent \"\(agents[i].name)\" made reusable")
    }

    /// Saves a new name or text. Where the agent works and its category are left as they are.
    public func update(_ changed: Agent) throws {
        let i = try index(of: changed.id, in: agents, "agent")
        let old = agents[i]
        var agent = changed
        (agent.scope, agent.category) = (old.scope, old.category)
        guard agent != old else { return }
        let isRenamed = agent.name != old.name
        if isRenamed { agent.name = try validAgentName(agent.name, for: agent.scope, except: agent.id) }
        agent.updated = now(after: agent.updated)
        var comments = comments
        try records.transaction {
            try records.update(agent)
            if isRenamed { comments = try records.comments() }    // They show the new name.
        }
        if isRenamed {
            self.comments = comments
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
