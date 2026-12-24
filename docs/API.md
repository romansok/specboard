# Specboard API

A local API for reading and editing projects, tasks and specs. It runs inside the app, so:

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
| `GET` | `/v1/projects/{project}/specs` | A project's specs |
| `POST` | `/v1/projects/{project}/specs` | New spec |
| `GET` `PATCH` `DELETE` | `/v1/specs/{spec}` | One spec |

- `{project}` is the `id` or the key, such as `WEB`.
- `{task}` is the `id` or the key, such as `WEB-5`.
- `{spec}` is the `id`.

Common rules:

- Request and response bodies are JSON in UTF-8, up to 10 MB per request.
- `POST` returns `201` with the new record. `GET` and `PATCH` return `200` with the full record. `DELETE` returns `204` with no body.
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

Deleting a project also deletes all its tasks and specs.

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
  "specId": "9C4965C0-…",
  "createdAt": "2026-12-24T14:12:21.573Z",
  "updatedAt": "2026-12-24T14:12:21.573Z"
}
```

| Field | Values | Default when creating |
|---|---|---|
| `title` | One line, not empty | Required |
| `description` | Free text | Empty |
| `status` | `backlog`, `todo`, `in_progress`, `done`, `wont_do` (dropped, shown as Won't Do) | `todo` |
| `priority` | `low`, `medium`, `high`, `urgent` | `medium` |
| `type` | `task`, `feature`, `bug`, `research` | `task` |
| `labels` | List of strings without commas. Replaces the whole list | `[]` |
| `specId` | The `id` of a spec in the same project, or `null` to remove the link | `null` |

`PATCH` accepts all of these fields, and also:

- `before`: the position in the column. Takes a task from the same column, and moves the edited task before it. `null` moves it to the end of the column. Changing `status` without `before` puts the task at the end of its new column.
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

The list follows the order of the columns, and the board's order inside each column. Filters, which can be combined: `status`, `specId`, and `search` (looks in the key, title, description and labels):

```bash
curl -G "$URL/projects/WEB/tasks" -d status=todo --data-urlencode "search=sign-in"
```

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

## Protection against overwriting

You can edit in the app while another program works through the API. To avoid overwriting a change made in the meantime, send the `updatedAt` from your last read when you `PATCH` a task or a spec:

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
| 409 | `conflict` | The project key is taken, or the record changed after `ifUpdatedAt` |
| 411 | `invalid` | `Content-Length` is missing (chunked bodies aren't supported) |
| 413 | `too_large` | The request is over 10 MB |
| 431 | `invalid` | The request headers are too large |
| 500 | `storage` | Saving to disk failed, and the change was not made |

If the connection itself is refused, the app is probably closed.
