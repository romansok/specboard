/// The addresses of the API.
enum Route {
    case root, projects, project(String), tasks(project: String), specs(project: String), agents(project: String)
    case task(String), comments(task: String), changes(task: String), comment(String), spec(String)
    case reusableAgents, agent(String), assignment(agent: String, project: String)

    init?(_ path: [String]) {
        guard path.first == "v1" else { return nil }
        switch path.count {
        case 1: self = .root
        case 2 where path[1] == "projects": self = .projects
        case 3 where path[1] == "projects": self = .project(path[2])
        case 4 where path[1] == "projects" && path[3] == "tasks": self = .tasks(project: path[2])
        case 4 where path[1] == "projects" && path[3] == "specs": self = .specs(project: path[2])
        case 4 where path[1] == "projects" && path[3] == "agents": self = .agents(project: path[2])
        case 5 where path[1] == "projects" && path[3] == "agents": self = .assignment(agent: path[4], project: path[2])
        case 3 where path[1] == "tasks": self = .task(path[2])
        case 4 where path[1] == "tasks" && path[3] == "comments": self = .comments(task: path[2])
        case 4 where path[1] == "tasks" && path[3] == "changes": self = .changes(task: path[2])
        case 3 where path[1] == "comments": self = .comment(path[2])
        case 3 where path[1] == "specs": self = .spec(path[2])
        case 2 where path[1] == "agents": self = .reusableAgents
        case 3 where path[1] == "agents": self = .agent(path[2])
        default: return nil
        }
    }
}
