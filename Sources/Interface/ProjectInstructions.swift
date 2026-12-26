import AppKit
import SwiftUI

/// What to put in the CLAUDE.md of a project that is managed on the board.
enum ProjectInstructions {
    static func text(projectKey: String?) -> String {
        """
        ## Task board (Specboard)

        This project is managed on the Specboard board **\(projectKey ?? "{KEY}")**, through the `specboard` MCP tools.
        The board is the source of truth for tasks, specs and agents. The user is `admin`.

        ### Two types of agents

        `list_agents` shows every agent that can work here. Its `type` is one of:

        - **`project`**: made for this project, and works only here. It knows this project's code, tools and rules.
        - **`reusable`**: a general role, such as a code reviewer, shared by several projects. Its instructions are the same in all of them.

        Both work the same way on a task. When two agents fit equally well, choose the project agent.

        ### Every task goes through agents

        1. Find or create the task on the board before you start any work.
        2. Choose who works on it: `list_agents`, then `get_agent`. **A task can have several agents.** Pick every agent the task needs, for example one to build and another to test.
        3. If no agent fits the task, or a part of it, stop and suggest one of these to the user. Act only after they approve, and then use the agent.
           - A reusable agent that isn't in this project yet: look in `list_reusable_agents`, and add it with `assign_agent`.
           - A new project agent, if the work depends on this project: suggest its name and instructions, and use `create_agent`.
           - A new reusable agent, if the role would be useful in other projects too: suggest the same, and use `create_reusable_agent`, then `assign_agent`.
        4. When there are several agents, write a comment that says which agent does what, and in what order.
        5. Do each part as its agent: follow that agent's instructions, and send its name as `actingAs` in every call. Switch agents between parts, or give each agent its own subagent. Never use the name of an agent that isn't doing the work.

        ### While you work

        - **Before starting:** read the task, its comments and its linked spec. Then move the task to `in_progress`.
        - **Status:** keep it true at all times. Whoever changes it becomes an owner of the task, so a task can have several owners.
          - `done`: every agent finished its part, and the result was checked.
          - `wont_do`: dropped. Explain why in a comment.
        - **Specs:** if the work changes what was planned, update the spec. Set it to `implemented` when everything in it is done.
        - **Tasks:** add a task for any extra work you find, and link it to its spec. Don't do it silently.
        - **Comments:** each agent writes one when it makes a decision, gets stuck or finishes its part. Say what was done, how it was checked and what is left.

        ### How agents work together

        - To ask or hand over something, comment on the task and start with the agent's name, such as `@backend-developer`.
        - A comment doesn't start the other agent. Continue as that agent yourself: read its instructions, do its part and reply under its name.
        - Before moving a task to `done`, make sure every comment addressed to an agent was answered.
        - Write `@admin` for a decision only the user can make, and also ask them in the chat.

        ### Rules

        - Read a spec, description or agent right before you replace its text. If the board says it changed, read it again and merge.
        - Changing a reusable agent changes it in every project it is assigned to. Ask the user first, and never put details of this project in it.
        - Nothing can be deleted through the tools. If something should be deleted, ask the user.
        - If the board isn't available, ask the user to open Specboard. Don't work around it.
        - Write on the board in the language the project already uses.

        """
    }
}

struct ProjectInstructionsView: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var copied = false
    let projectKey: String?

    var body: some View {
        let text = ProjectInstructions.text(projectKey: projectKey)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("CLAUDE.md Instructions").font(.title2.bold())
                Text("Add this to the CLAUDE.md file of the project that works with \(projectKey.map { "the board \($0)" } ?? "a board"). It tells Claude how to use tasks, specs, agents and comments.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                Text(text).font(.system(size: 12, design: .monospaced)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .boxedEditor()
            HStack {
                if copied { Label("Copied", systemImage: "checkmark").foregroundStyle(.secondary) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copy") {
                    NSPasteboard.general.copy(text)
                    copied = true
                }
                .buttonStyle(.borderedProminent).tint(Theme.action).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 720, height: 560)
    }
}
