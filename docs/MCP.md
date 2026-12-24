# Specboard MCP server

Lets an AI assistant, such as Claude, work with your projects, tasks and specs. It is a small program inside the app that speaks the [Model Context Protocol](https://modelcontextprotocol.io) and passes requests to the [local API](API.md).

- Specboard has to be open. If it is closed, the assistant is told to ask you to open it.
- Changes appear in the app right away.
- **The assistant can read, create and edit, but not delete.** Only you can delete, in the app.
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

## Tools

| Tool | What it does | Arguments (**required** in bold) |
|---|---|---|
| `list_projects` | Lists all projects | |
| `create_project` | Creates a project | **`name`**, `key` |
| `rename_project` | Changes a project's name | **`project`**, **`name`** |
| `list_tasks` | Lists a project's tasks in board order | **`project`**, `status`, `specId`, `search` |
| `get_task` | Reads one task | **`task`** |
| `create_task` | Adds a task | **`project`**, **`title`**, `description`, `status`, `priority`, `type`, `labels`, `specId` |
| `update_task` | Edits or moves a task | **`task`**, the fields of `create_task` except `project`, `before`, `ifUpdatedAt` |
| `list_specs` | Lists a project's specs, without their text | **`project`**, `status`, `search` |
| `get_spec` | Reads one spec with its text | **`spec`** |
| `create_spec` | Adds a spec | **`project`**, **`title`**, `body`, `status` |
| `update_spec` | Edits a spec | **`spec`**, `title`, `body`, `status`, `ifUpdatedAt` |

- `project` is a key such as `WEB`, or an id. `task` is a key such as `WEB-5`, or an id. `spec` is an id.
- `status` of a task is `backlog`, `todo`, `in_progress`, `done` or `wont_do`. Use `wont_do` for a task that was dropped, since tasks can't be deleted here.
- `labels` is a list, such as `["ui", "login"]`. In `update_task` it replaces the whole list.
- The fields, their values and defaults are the same as in the [API](API.md). Results are the API's JSON.

## Protecting your text

To replace the `body` of a spec or the `description` of a task, the assistant must also send `ifUpdatedAt`: the time of the version it read. If you edited the record since then, nothing is saved, and the assistant is told to read it again and merge.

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
