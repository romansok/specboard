# Specboard API

A local API for reading and editing projects, tasks, comments, specs and agents. It runs inside the app, so:

- It is available only while the app is open, and only to programs on the same Mac.
- Every change is saved and shown on screen right away, even if the record is open for editing.
- The API and the interface follow the same rules.

To connect an AI assistant, use the [MCP server](MCP.md), which works through this API.

## Connecting

The address is usually `http://127.0.0.1:4747/v1`. If port 4747 is taken, the app picks another free port. Each time it opens, the app writes the current address to this file:

```
~/Library/Application Support/Specboard/api.json
```

```json
{
  "url" : "http://127.0.0.1:4747/v1"
}
```

Read the file before connecting instead of hard-coding the address:

```bash
URL=$(plutil -extract url raw -o - ~/Library/Application\ Support/Specboard/api.json)

curl "$URL/projects"
```

The address is also in the app's **API** menu.

There is no key or sign-in: any program running on this Mac can read and change the data. Requests sent by web pages are refused with `403`. A request counts as coming from a web page if it has an `Origin` header, has a `Sec-Fetch-Site` header other than `none`, or has a `Host` other than `127.0.0.1` or `localhost`.

## Operations

| Method | Address | Result |
|---|---|---|
| `GET` | `/v1` | Connection check |
| `GET` | `/v1/projects` | All projects |
| `POST` | `/v1/projects` | New project |
| `GET` `PATCH` `DELETE` | `/v1/projects/{project}` | One project |
| `GET` | `/v1/projects/{project}/tasks` | A project's tasks |
| `POST` | `/v1/projects/{project}/tasks` | New task |
| `GET` `PATCH` `DELETE` | `/v1/tasks/{task}` | One task |
| `GET` | `/v1/tasks/{task}/comments` | A task's comments |
| `POST` | `/v1/tasks/{task}/comments` | New comment |
| `GET` `DELETE` | `/v1/comments/{comment}` | One comment |
| `GET` | `/v1/tasks/{task}/changes` | A task's log |
| `GET` | `/v1/projects/{project}/specs` | A project's specs |
| `POST` | `/v1/projects/{project}/specs` | New spec |
| `GET` `PATCH` `DELETE` | `/v1/specs/{spec}` | One spec |
| `GET` | `/v1/projects/{project}/agents` | The agents that work in a project, of both types |
| `POST` | `/v1/projects/{project}/agents` | New project agent |
| `PUT` `DELETE` | `/v1/projects/{project}/agents/{agent}` | Assign a reusable agent to a project, or unassign it |
| `GET` | `/v1/agents` | All reusable agents |
| `POST` | `/v1/agents` | New reusable agent |
| `GET` `PATCH` `DELETE` | `/v1/agents/{agent}` | One agent of either type |

- `{project}` is the `id` or the key, such as `WEB`.
- `{task}` is the `id` or the key, such as `WEB-5`.
- `{comment}`, `{spec}` and `{agent}` are the `id`.

Common rules:

- Request and response bodies are JSON in UTF-8, up to 10 MB per request.
- `POST` returns `201` with the new record. `GET`, `PATCH` and `PUT` return `200` with the full record. `DELETE` returns `204` with no body.
- `PATCH` changes only the fields you send. If any of them is invalid, nothing changes.
- An unknown field or filter is refused, so a typo is never silently ignored.
- **Deleting is permanent. There is no confirmation and no undo.**

## Projects

```json
{"id": "4E08EEDB-…", "key": "WEB", "name": "New website"}
```

| Field | Create | Edit | Notes |
|---|---|---|---|
| `name` | Required | Yes | One line, not empty |
| `key` | Optional | No | 1 to 6 capital English letters or digits, unique. Chosen from the name if not sent |

```bash
curl -X POST "$URL/projects" -d '{"name":"New website","key":"WEB"}'
```

Deleting a project also deletes all its tasks, specs and project agents. Reusable agents are kept.

## Tasks

```json
{
  "id": "65E7F3A8-…",
  "key": "WEB-1",
  "projectId": "4E08EEDB-…",
  "title": "Sign-in button",
  "description": "",
  "status": "todo",
  "priority": "high",
  "type": "feature",
  "labels": ["ui"],
  "specIds": ["9C4965C0-…"],
  "specId": "9C4965C0-…",
  "owners": ["backend-developer", "admin"],
  "commentCount": 2,
  "createdAt": "2026-12-24T14:12:21.573Z",
  "updatedAt": "2026-12-24T14:12:21.573Z"
}
```

| Field | Values | Default when creating |
|---|---|---|
| `title` | One line, not empty | Required |
| `description` | Markdown | Empty |
| `status` | `backlog`, `todo`, `in_progress`, `done`, `wont_do` (dropped, shown as Won't Do) | `todo` |
| `priority` | `low`, `medium`, `high`, `urgent` | `medium` |
| `type` | `task`, `feature`, `bug`, `research` | `task` |
| `labels` | List of strings without commas. Replaces the whole list | `[]` |
| `specIds` | List of the `id`s of specs in the same project. Replaces the whole list | `[]` |
| `specId` | For programs written before a task could have several specs. Reads the first spec, or `null`. Writing it replaces all the links with this one, and `null` removes them all. Can't be sent together with `specIds` | `null` |

`owners` lists everyone who changed the task's status, by name, in the order they first did. Creating, editing and reordering a task don't count. It can't be set directly: see [Working as an agent](#working-as-an-agent).

`PATCH` accepts all of these fields, and also:

- `before`: the position in the column. Takes a task from the same column, and moves the edited task before it. `null` moves it to the end of the column. Changing `status` without `before` puts the task at the end of its new column.
- `edits`: changes parts of the `description`. See [Editing part of a text](#editing-part-of-a-text).
- `ifUpdatedAt`: protection against overwriting, described below.

```bash
# New tasks
curl -X POST "$URL/projects/WEB/tasks" -d '{"title":"Sign-in button","priority":"high","labels":["ui"]}'
curl -X POST "$URL/projects/WEB/tasks" -d '{"title":"Home page"}'
curl -X POST "$URL/projects/WEB/tasks" -d '{"title":"Contact form"}'

# Move before another task in the same column
curl -X PATCH "$URL/tasks/WEB-3" -d '{"before":"WEB-2"}'

# Move to Done
curl -X PATCH "$URL/tasks/WEB-2" -d '{"status":"done"}'
```

The list doesn't include `description`: read it with `GET /v1/tasks/{task}`. It follows the order of the columns, and the board's order inside each column. Filters, which can be combined: `status`, `specId` (tasks linked to this spec, alone or among others), `owner` (an agent's name, or `admin`), and `search` (looks in the key, title, description and labels):

```bash
curl -G "$URL/projects/WEB/tasks" -d status=todo --data-urlencode "search=sign-in"
```

Deleting a task also deletes its comments and its log.

## Comments

The conversation about a task, between agents and `admin`.

```json
{
  "id": "B2D4C1A0-…",
  "taskId": "65E7F3A8-…",
  "author": "backend-developer",
  "body": "@qa The sign-in button is ready for testing.",
  "createdAt": "2026-12-24T18:20:45.102Z"
}
```

```bash
curl -X POST "$URL/tasks/WEB-1/comments" -H "X-Specboard-Agent: backend-developer" -d '{"body":"@qa Ready for testing."}'
```

- `body` is Markdown. It is required and can't be blank.
- `author` is whoever sent the request: the agent in the [`X-Specboard-Agent`](#working-as-an-agent) header, or `admin`. It follows an agent's new name, and stays after the agent is deleted.
- The list is sorted from oldest to newest.
- Comments can't be edited. A comment doesn't change the task's `updatedAt`.

## Task log

Everything that was changed in a task, from oldest to newest. It is written by the app and can't be edited.

```json
{
  "author": "backend-developer",
  "field": "status",
  "from": "todo",
  "to": "in_progress",
  "changedAt": "2026-12-24T18:21:03.480Z"
}
```

- `field` is `created`, `title`, `description`, `status`, `priority`, `type`, `labels` or `spec`.
- `from` and `to` are the values before and after, as text. Labels are separated by commas, and a spec is written by its title, with a separate change for each spec that was linked or unlinked. An empty value is `""` or `null`.
- Continuous edits by `admin` to a title, description or labels count as one change, because the app saves on every key. Each edit by an agent is listed.
- `?text=short` cuts each `from` and `to` to 200 characters, for a log with long descriptions. Without it, they are complete.
- Changing the order inside a column isn't listed. Comments are listed only in the conversation.
- Changes made before version 1.9 weren't recorded.

## Specs

```json
{
  "id": "9C4965C0-…",
  "projectId": "4E08EEDB-…",
  "title": "Sign-in",
  "body": "## Goal\nSign in with Google",
  "status": "draft",
  "createdAt": "2026-12-24T14:12:21.520Z",
  "updatedAt": "2026-12-24T14:12:21.520Z"
}
```

| Field | Values | Default when creating |
|---|---|---|
| `title` | One line, not empty | Required |
| `body` | Markdown | The app's spec template. Send `""` for an empty spec |
| `status` | `draft`, `ready`, `implemented` | `draft` |

```bash
curl -X POST "$URL/projects/WEB/specs" -d '{"title":"Sign-in","body":"## Goal\nSign in with Google"}'
```

- **The list leaves out `body`** to stay short. Read the text with `GET /v1/specs/{spec}`.
- The list is sorted from newest to oldest. Filters: `status` and `search` (looks in the title and text).
- `body` in a `PATCH` replaces the whole text.
- Deleting a spec doesn't delete its linked tasks. It only removes the link.

## Agents

An agent is an AI worker: a name, and Markdown instructions that say what it does and how. There are two types:

- `project`: made for one project, and works only there.
- `reusable`: works in every project it is assigned to, with the same instructions. It can be in none. Reusable agents are kept in categories.

```json
{
  "id": "1F0B7C52-…",
  "type": "project",
  "projects": ["WEB"],
  "projectId": "4E08EEDB-…",
  "category": null,
  "name": "backend-developer",
  "body": "## Role\nBuilds and tests the server",
  "createdAt": "2026-12-24T18:02:11.310Z",
  "updatedAt": "2026-12-24T18:02:11.310Z"
}
```

| Field | Values | When creating |
|---|---|---|
| `name` | One line, up to 60 characters. Can't be `admin`. No two agents that work in the same project can share a name, and no two reusable agents, ignoring capital letters | Required |
| `category` | Only for a reusable agent. One line, up to 60 characters, or `null` for none | `null` |
| `body` | Markdown | Required |

- **Lists have a `summary` instead of `body`**: the first line of the instructions that isn't a heading. Read the full text with `GET /v1/agents/{agent}`.
- `type`, `projects` and `projectId` can't be set in a `PATCH`. `projects` lists the keys of the projects the agent works in. `projectId` is `null` for a reusable agent.
- A project's list has its own agents first, then the reusable ones, each from oldest to newest.
- Filter of both lists: `search` (looks in the name, the category and the instructions). The list of reusable agents also has the filter `category`.
- `body` in a `PATCH` replaces all the instructions.
- A change to a reusable agent applies in all its projects.
- Deleting an agent also removes it from the owners of its tasks, and a reusable agent from all its projects.

### Categories

```bash
curl -X PATCH "$URL/agents/$AGENT" -d '{"category":"Development"}'
```

- A category exists while an agent is in it. Using a new name makes a new category, and it is gone when its last agent leaves.
- Capital letters don't matter: `development` puts the agent in an existing `Development`.
- To rename a category, change it for each of its agents, or once in the app.
- Changing the category doesn't change the agent's `updatedAt`.

### Assigning a reusable agent

```bash
curl -X PUT "$URL/projects/WEB/agents/$AGENT"
```

- `PUT` needs no body, and returns the agent. Assigning it again changes nothing.
- `DELETE` at the same address unassigns it. The agent itself, and what it did in the project, are kept.
- Neither changes the agent's `updatedAt`.
- A project agent can't be assigned (`400`). If the project already has an agent with the same name, the response is `409`.
- A project agent can be turned into a reusable one only in the app.

### Working as an agent

A request belongs to `admin`, the person using the app, unless it names an agent in the `X-Specboard-Agent` header:

```bash
curl -X PATCH "$URL/tasks/WEB-1" -H "X-Specboard-Agent: backend-developer" -d '{"status":"in_progress"}'
```

- The agent becomes an owner of a task when it changes the task's status.
- The app's log lists the request, and any change it made, under the agent's name.
- The agent has to work in the project in the address: be one of its own agents, or be assigned to it. Otherwise the response is `400`, and says which agents work there, or that the agent is a reusable one that isn't assigned.
- For requests that belong to no project, such as the list of projects or a reusable agent, any agent will do.
- Encode names that aren't in English the way web addresses are encoded (UTF-8 percent-encoding).

The name is not a password: any program on this Mac can use any agent's name.

## Editing part of a text

To change part of a `body` or a `description`, send `edits` in the `PATCH` instead of the whole text. This ticks one requirement in a spec:

```bash
curl -X PATCH "$URL/specs/$SPEC" -d '{"edits":[{"find":"- [ ] Sign in with Google","replace":"- [x] Sign in with Google"}]}'
```

- `find` has to match the text exactly, including capital letters and spaces, and be in it once. If it isn't there, the response is `409`. If it is there more than once, the response is `400`: include more of the text around it.
- Edits are made in order, and are saved together or not at all.
- An edit can't overwrite a change made elsewhere in the text, so `ifUpdatedAt` isn't needed.
- `edits` can't be sent together with the full `body` or `description`.

## Protection against overwriting

You can edit in the app while another program works through the API. To avoid overwriting a change made in the meantime, send the `updatedAt` from your last read when you `PATCH` a task, a spec or an agent:

```bash
curl -X PATCH "$URL/specs/$SPEC" -d '{"body":"New text","ifUpdatedAt":"2026-12-24T14:12:21.520Z"}'
```

If the record has changed since then, the response is `409` and nothing is saved. Read the record again, merge your change and retry. This is recommended whenever you edit `body` or `description`. Without this field, the last edit wins.

## Errors

```json
{"error": {"code": "not_found", "message": "The task no longer exists."}}
```

`code` is stable and meant for programs. `message` is meant for people and may change.

| Status | `code` | Meaning |
|---|---|---|
| 400 | `invalid` | Invalid field, value, filter or HTTP request |
| 403 | `forbidden` | The request came from a web page |
| 404 | `not_found` | The record or address doesn't exist |
| 405 | `method_not_allowed` | This address doesn't support the method |
| 409 | `conflict` | The project key or agent name is taken, the record changed after `ifUpdatedAt`, or the text to `find` isn't there |
| 411 | `invalid` | `Content-Length` is missing (chunked bodies aren't supported) |
| 413 | `too_large` | The request is over 10 MB |
| 431 | `invalid` | The request headers are too large |
| 500 | `storage` | Saving to disk failed, and the change was not made |

If the connection itself is refused, the app is probably closed.
