import AppKit
import SwiftUI

/// What to put in the CLAUDE.md of a project that is managed on the board.
enum ProjectInstructions {
    static func text(projectKey: String?) -> String {
        """
        ## Spec-driven development with Specboard

        This project is built with **spec-driven development**, on the Specboard board **\(projectKey ?? "{KEY}")**, through the `specboard` MCP tools.
        A spec says what to build and why, tasks carry it out, and the code follows the spec. The board is the source of truth for all three, and for the agents that do the work. The user is `admin`.

        ### The spec comes first

        1. **Find the spec.** Look for one that covers the request: `list_specs`, then `get_spec`. If there is none, write it with `create_spec`, as a `draft`: the goal, requirements that can be checked, what is out of scope, the plan and the success criteria.
        2. **Get it approved.** Ask the user about anything that is open instead of guessing, and ask them to review the spec. Set it to `ready` only after they approve. **Don't write code for a `draft`.**
        3. **Break it into tasks.** Small ones, each linked to its spec, or to several, with `specIds`. Together they cover every requirement.
        4. **Build it,** task by task, as described below.
        5. **Check it against the spec.** Tick a requirement in the spec, with `edits` in `update_spec`, only after you checked that it works. Set the spec to `implemented` when all of them are ticked and its tasks are closed.

        **When the plan changes,** change the spec before the code. If what will be built is different, set the spec back to `draft` and get it approved again.

        **Without a new spec:** a fix that makes the code do what a spec already says, or a small change with nothing to decide. It still needs a task, linked to the spec it belongs to if there is one.

        ### Agents do the work

        `list_agents` shows every agent that can work here. Its `type` is one of:

        - **`project`**: made for this project, and works only here. It knows this project's code, tools and rules.
        - **`reusable`**: a general role, such as a code reviewer, shared by several projects. Its instructions are the same in all of them. Reusable agents are kept in categories, such as Development or Design.

        Both work the same way. When two agents fit equally well, choose the project agent.

        1. Before you write a spec or start a task, choose who does it: `list_agents`, then `get_agent`. **A task can have several agents.** Pick every agent it needs, for example one to build and another to test.
        2. If no agent fits the work, or a part of it, stop and suggest one of these to the user. Act only after they approve, and then use the agent.
           - A reusable agent that isn't in this project yet: look in `list_reusable_agents`, and add it with `assign_agent`.
           - A new project agent, if the work depends on this project: suggest its name and instructions, and use `create_agent`.
           - A new reusable agent, if the role would be useful in other projects too: suggest the same and a category, one that already exists if it fits. Use `create_reusable_agent`, then `assign_agent`.
        3. When a task has several agents, write a comment that says which agent does what, and in what order.
        4. Do each part as its agent: follow that agent's instructions, and send its name as `actingAs` in every call. Switch agents between parts, or give each agent its own subagent. Never use the name of an agent that isn't doing the work.

        ### While you work on a task

        - **Before starting:** read the task, its comments and its spec. Then move the task to `in_progress`.
        - **Status:** keep it true at all times. Whoever changes it becomes an owner of the task, so a task can have several owners.
          - `done`: every agent finished its part, and the result was checked against the spec.
          - `wont_do`: dropped. Explain why in a comment.
        - **Extra work you find:** add a task for it and link it to the spec. Don't do it silently.
        - **Comments:** each agent writes one when it makes a decision, gets stuck or finishes its part. Say what was done, how it was checked and what is left.

        ### How agents work together

        - To ask or hand over something, comment on the task and start with the agent's name, such as `@backend-developer`.
        - A comment doesn't start the other agent. Continue as that agent yourself: read its instructions, do its part and reply under its name.
        - Before moving a task to `done`, make sure every comment addressed to an agent was answered.
        - Write `@admin` for a decision only the user can make, and also ask them in the chat.

        ### Rules

        - To change part of a spec, description or agent, send `edits` to `update_spec`, `update_task` or `update_agent`. To replace all of its text, read it right before. If the board says it changed, read it again and merge.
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
                Text("Add this to the CLAUDE.md file of the project that works with \(projectKey.map { "the board \($0)" } ?? "a board"). It tells Claude to start from a spec, and how to use tasks, agents and comments.")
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
