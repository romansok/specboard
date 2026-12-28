# Specboard

A Mac app for managing tasks, writing specs and organizing AI agents, with full support for right-to-left writing in Hebrew. Built with Swift, SwiftUI and SQLite. The only outside code is [Mermaid](https://mermaid.js.org), which draws the diagrams. A copy is included in `Resources/mermaid`, so nothing is downloaded.

- Build: `./build.sh` creates `Specboard.app` (Apple's Command Line Tools are enough)
- Checks: `swift run CoreCheck`
- Data: `~/Library/Application Support/Specboard/specboard.sqlite`
- Log: `~/Library/Application Support/Specboard/logs/specboard.log` (Help → Open Log File) has app launches, API requests, data changes with who made them, and errors, without the text of tasks, comments, specs or agents. At 100 MB the file becomes `specboard.previous.log`, replacing the one before it, so the log never takes more than 200 MB
- Importing specs: File → Import Specs… loads `.md` files, or a whole folder with its subfolders, into the project you choose. The file name becomes the spec name
- Agents: each has a name and Markdown instructions. A project agent works in one project. A reusable agent is listed next to the projects, in a category of your choice, and works in every project you assign it to. Whoever changes a task's status, an agent or you (`admin`), becomes one of its owners
- Comments: each task has a conversation, where agents and you can write to each other in Markdown
- Open task: drag its edge to change its width, or let it fill the window. Its description is Markdown, with the same Write, Split and Read views as a spec. A task can be linked to several specs, and a spec to many tasks, from either side
- Diagrams: a `mermaid` code block in a spec, agent, task or comment is shown as a diagram. They are drawn on your Mac, without internet. Hebrew works in them too
- Text size: ⌘+ and ⌘− make the text larger or smaller, and ⌘0 brings back the normal size
- Local API: available while the app is open. See [docs/API.md](docs/API.md)
- MCP server: lets assistants such as Claude read, create and edit projects, tasks, specs and agents, write comments and assign reusable agents, but not delete anything. See [docs/MCP.md](docs/MCP.md)
- Task log: each task lists who changed its title, description, status and other fields, with the values before and after
- Instructions for `CLAUDE.md`: Help → CLAUDE.md Instructions… has a text to copy into a project that works with the board. It sets up spec-driven development: spec, approval, tasks, code
- Running with separate data: `open --env SPECBOARD_DATA_DIR=/path Specboard.app`

## Code structure

- `Sources/Core`: the data and its rules, with no interface. Every change goes through `Store` (one file for each subject), which checks the rules, saves it through `Records` (the only file with SQL), and throws `StoreError` or `DatabaseError` if the change is refused
- `Sources/API`: the local API server. It uses the same `Store` as the interface, so changes appear right away
- `Sources/MCP`: the MCP server. It turns an assistant's requests into API requests. `Sources/SpecboardMCP` is the small program inside the app that runs it
- `Sources/Interface`: the interface. What is on screen is kept in `UI`, and forms being filled in are in `Drafts.swift`. User actions go through `ui.attempt`, which shows any error
  - `DiagramRenderer` is the only part that uses Mermaid. It turns a diagram into a picture, and has no network access
- `Sources/Specboard`: only starts the app, so the checks can load everything else
- `Sources/CoreCheck`: the checks for the core, API, MCP server, log and interface, including typing in real windows that stay off screen

## Building on GitHub

Every push to `main` and every pull request runs the checks and builds the app. The result, `Specboard.zip`, is on the run's page in the Actions tab, under Artifacts. The build is for Macs with Apple silicon.

The app is not notarized by Apple, so macOS blocks the first launch after downloading it. You can allow it in System Settings → Privacy & Security → Open Anyway.
