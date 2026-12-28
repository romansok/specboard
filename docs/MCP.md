# Specboard MCP server

Lets an AI assistant, such as Claude, work with your projects, tasks, comments, specs and agents. It is a small program inside the app that speaks the [Model Context Protocol](https://modelcontextprotocol.io) and passes requests to the [local API](API.md).

- Specboard has to be open. If it is closed, the assistant is told to ask you to open it.
- Changes appear in the app right away.
- **The assistant can read, create and edit, but not delete.** Only you can delete, or unassign a reusable agent from a project, in the app.
- There is nothing else to install.

## Connecting

### Claude Code

In Specboard, choose **API → Copy MCP Setup Command**, then paste the command in Terminal. It looks like this, with the location of your copy of the app:

```bash
claude mcp add --scope user specboard -- '/Applications/Specboard.app/Contents/MacOS/specboard-mcp'
```

`--scope user` makes it available in all your projects. Sessions that are already open need to be restarted. To check the connection, run `claude mcp list`. To disconnect, run `claude mcp remove --scope user specboard`.

If you move the app, remove the connection and add it again, because the command contains the app's location.

### Other apps

Any app that can start a local (stdio) MCP server works. Most use a settings file like this one:

```json
{
  "mcpServers": {
    "specboard": {
      "command": "/Applications/Specboard.app/Contents/MacOS/specboard-mcp"
    }
  }
}
```

## Instructions for your project

Choose **Help → CLAUDE.md Instructions…** in Specboard, copy the text, and add it to the `CLAUDE.md` file of the project you work on. It tells Claude to work by spec-driven development: write a spec first, ask you to approve it, break it into tasks, and check the result against it. It also covers how to choose agents of either type, ask you before adding one, and keep statuses and comments up to date. The text already has the key of the project that is open in Specboard.

## Agents

An agent is a name with Markdown instructions. There are two types:

- A **project agent** works only in its project. It is kept in the project's **Agents** tab.
- A **reusable agent** works in every project you assign it to, with the same instructions. It is listed next to the projects, in a category such as Development, and also appears in the **Agents** tab of each of its projects.

An assistant works on tasks and specs as one of them:

1. It finds a suitable agent with `list_agents` and reads its instructions with `get_agent`.
2. It sends the agent's name as `actingAs` with every call.
3. If no agent fits, it looks for a reusable one that isn't in the project yet with `list_reusable_agents`. Then it asks you whether to assign that one or create a new agent.

A task can have several agents, for example one that builds and another that tests. The assistant does each part under the name of the agent it belongs to.

`actingAs` is required for creating and editing tasks and specs, for writing comments, and for editing agents. It is optional for reading, for projects, and for creating or assigning an agent, because the assistant may not have chosen one yet. Changes made without it are recorded as `admin`, which is you.

Whoever changes a task's status becomes one of its **owners**: an agent, or `admin` when you do it in the app. A task can have several owners. The app's log lists everything an agent does under its name (**Help → Open Log File**):

```
2026-12-24T20:10:41.204+0200 INFO  agent "backend-developer": Task WEB-5 moved to in_progress
```

### Comments

Agents talk to each other, and to you, in the comments of a task. Each comment shows the name of the agent that wrote it, or `admin` for you. An agent can address another with `@` and its name, such as `@backend-developer`.

A comment doesn't start or notify another agent. It is read the next time an assistant works on that task.

## Tools

Every tool also takes `actingAs`, described above.

| Tool | What it does | Arguments (**required** in bold) |
|---|---|---|
| `list_projects` | Lists all projects | |
| `create_project` | Creates a project | **`name`**, `key` |
| `rename_project` | Changes a project's name | **`project`**, **`name`** |
| `list_tasks` | Lists a project's tasks in board order, without their descriptions | **`project`**, `status`, `specId`, `owner`, `search` |
| `get_task` | Reads one task with its description | **`task`** |
| `create_task` | Adds a task | **`project`**, **`title`**, `description`, `status`, `priority`, `type`, `labels`, `specIds` |
| `update_task` | Edits or moves a task | **`task`**, the fields of `create_task` except `project`, `before`, `edits`, `ifUpdatedAt` |
| `list_comments` | Reads the conversation about a task | **`task`** |
| `add_comment` | Adds a comment to a task | **`task`**, **`body`** |
| `list_task_changes` | Reads a task's log: who changed what, and when. Long values are cut to 200 characters unless `text` is `full` | **`task`**, `text` |
| `list_specs` | Lists a project's specs, without their text | **`project`**, `status`, `search` |
| `get_spec` | Reads one spec with its text | **`spec`** |
| `create_spec` | Adds a spec | **`project`**, **`title`**, `body`, `status` |
| `update_spec` | Edits a spec | **`spec`**, `title`, `body`, `edits`, `status`, `ifUpdatedAt` |
| `list_agents` | Lists the agents that work in a project, of both types, each with a one-line summary | **`project`**, `search` |
| `list_reusable_agents` | Lists all reusable agents, with the category and the projects of each | `category`, `search` |
| `get_agent` | Reads one agent with its instructions | **`agent`** |
| `create_agent` | Adds a project agent | **`project`**, **`name`**, **`body`** |
| `create_reusable_agent` | Adds a reusable agent, assigned to no project yet | **`name`**, **`category`**, **`body`** |
| `assign_agent` | Lets a reusable agent work in a project | **`project`**, **`agent`** |
| `update_agent` | Edits an agent. A reusable one changes in all its projects | **`agent`**, `name`, `category`, `body`, `edits`, `ifUpdatedAt` |

- `project` is a key such as `WEB`, or an id. `task` is a key such as `WEB-5`, or an id. `spec` and `agent` are ids.
- `status` of a task is `backlog`, `todo`, `in_progress`, `done` or `wont_do`. Use `wont_do` for a task that was dropped, since tasks can't be deleted here.
- `labels` is a list, such as `["ui", "login"]`. In `update_task` it replaces the whole list.
- `specIds` is a list of the specs a task carries out, and works the same way. The `specId` filter of `list_tasks` finds the tasks linked to one spec.
- The fields, their values and defaults are the same as in the [API](API.md). Results are the API's JSON, without what would only fill the assistant's memory:
  - Lists leave out long texts and ids that aren't needed. The full text comes from `get_task`, `get_spec` or `get_agent`.
  - The answer to a change leaves out the `body` or `description`. If the assistant didn't send that text, it also leaves out `updatedAt`, so the assistant has to read the text before replacing it.

## Protecting your text

To replace the `body` of a spec or an agent, or the `description` of a task, the assistant must also send `ifUpdatedAt`: the time of the version it read. If you edited the record since then, nothing is saved, and the assistant is told to read it again and merge.

To change only a part, such as ticking one requirement, the assistant sends `edits`: the exact text to find, and what to put in its place. The rest of the text isn't touched, so your other changes are safe. If the part isn't there anymore, nothing is saved.

Other fields, such as a title or status, can be changed without it, and the last edit wins.

## Privacy

The server itself talks only to the app, on your Mac. Whatever the assistant reads through it, such as the text of a spec, is sent to the company that runs the assistant, like anything else in your conversation.

## Troubleshooting

| Problem | What to do |
|---|---|
| "Specboard isn't open" | Open the app and try again. If it is open, look in its **API** menu to see that the API is running |
| The tools don't appear | Restart the assistant. In Claude Code, run `claude mcp list` to see the connection |
| It worked and then stopped after moving the app | Connect again with the new location |
| A request failed | The app's log lists every request and why it was refused: **Help → Open Log File** |

## Technical details

- Transport: stdio, one JSON-RPC message on each line.
- Protocol revisions: `2026-07-28`, and with a handshake `2025-11-25`, `2025-06-18`, `2025-03-26` and `2024-11-05`.
- The address of the API is read from the app's connection file for every request, so the app can be closed and opened again without restarting the assistant.
- `SPECBOARD_DATA_DIR` in the server's environment selects another data folder, like in the app.
