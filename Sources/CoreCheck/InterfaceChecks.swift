import AppKit
@testable import Core
@testable import Interface
import SwiftUI

/// What is on screen, and what the person's actions do to it.
@MainActor
func checkScreenState(in dir: URL) throws {
    let suite = "specboard-check-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = try Store(directory: dir.appendingPathComponent("screen")), ui = UI(log: .disabled, defaults: defaults)
    ui.keepValidPlace(in: store)
    check(ui.projectID == nil, "no project is open before there is one")
    let web = try store.addProject(name: "Web", key: "WEB"), other = try store.addProject(name: "Other", key: "OTH")
    let spec = try store.addSpec(projectID: web.id, title: "Login"), task = try store.addTask(projectID: web.id, title: "a", specIDs: [spec.id])
    ui.keepValidPlace(in: store)
    check(ui.projectID == web.id && UI(log: .disabled, defaults: defaults).projectID == web.id, "the open project is remembered")

    ui.search = "x"
    ui.show(spec)
    check(ui.tab == .specs && ui.specID == spec.id && ui.search.isEmpty, "opening a spec")
    ui.search = "x"
    ui.show(task)
    check(ui.tab == .board && ui.taskID == task.id && ui.search.isEmpty, "opening a task")
    ui.search = "x"
    ui.projectID = other.id
    check(ui.taskID == nil && ui.specID == nil && ui.search.isEmpty, "changing project closes what was open")
    ui.show(task)
    check(ui.projectID == web.id && ui.taskID == task.id, "opening a task in another project")
    ui.addSpec(to: other.id, in: store)
    check(ui.projectID == other.id && ui.tab == .specs && store.spec(ui.specID)?.projectID == other.id && ui.errorMessage == nil, "a new spec is opened")
    ui.addSpec(to: "missing", in: store)
    check(ui.errorMessage == "Your last change was not saved: The project no longer exists.", "a refused action shows why")
    ui.errorMessage = nil
    check(ui.attempt(failure: "The export failed", { () throws -> Int in throw StoreError.invalid("No.") }) == nil && ui.errorMessage == "The export failed: No.", "an error names the action")
    ui.errorMessage = nil

    let title = ui.field(\BoardTask.title, of: task, current: { store.task(task.id) }, save: store.update)
    title.wrappedValue = "b"
    var outside = store.task(task.id)!
    outside.description = "from the API"
    try store.update(outside)
    title.wrappedValue = "c"
    check(title.wrappedValue == "c" && store.task(task.id)?.description == "from the API", "editing one field keeps outside changes to others")
    let second = try store.addTask(projectID: web.id, title: "second")
    check(ui.drop([second.id], on: .todo, before: store.task(task.id), in: store) && store.column(.todo, in: web.id).map(\.id) == [second.id, task.id], "dropping a task on another puts it first")
    check(ui.drop([second.id], on: .done, in: store) && store.task(second.id)?.status == .done, "dropping a task on a column moves it")
    check(!ui.drop([task.id], on: .todo, before: task, in: store) && !ui.drop(["text"], on: .todo, in: store) && !ui.drop([], on: .todo, in: store) && ui.errorMessage == nil, "a drop that means nothing is ignored")
    let billing = try store.addSpec(projectID: web.id, title: "Billing")
    for linked in [task, second] { ui.isLinked(linked, to: billing, in: store).wrappedValue = true }
    check(store.tasks(linkedTo: billing.id).map(\.id) == [task.id, second.id] && store.task(task.id)?.specIDs == [spec.id, billing.id], "several tasks can be linked to a spec, and keep their other specs")
    ui.isLinked(task, to: billing, in: store).wrappedValue = false
    check(!ui.isLinked(task, to: billing, in: store).wrappedValue && ui.isLinked(second, to: billing, in: store).wrappedValue && store.task(task.id)?.specIDs == [spec.id] && ui.errorMessage == nil, "unlinking a task leaves the others linked")
    try store.deleteTask(task.id)
    title.wrappedValue = "d"
    check(title.wrappedValue == "a" && ui.errorMessage == nil && store.task(task.id) == nil, "typing in a task that was just deleted is harmless")
    try store.deleteProject(other.id)
    ui.keepValidPlace(in: store)
    check(ui.projectID == web.id, "deleting the open project opens another")

    (ui.taskID, ui.isTaskFull, ui.taskWidth) = (second.id, true, 500)
    let reopened = UI(log: .disabled, defaults: defaults)
    ui.taskID = nil
    check(!ui.isTaskFull && reopened.taskWidth == 500 && !reopened.isTaskFull, "closing a task that fills the window brings back the board, and its width is remembered")
    check(TaskPane.shown(330, textScale: 1, in: 1000) == 330 && TaskPane.shown(330, textScale: 2, in: 1000) == 462 && TaskPane.shown(900, textScale: 1, in: 1000) == 760 && TaskPane.shown(900, textScale: 1, in: 300) == 280
        && TaskPane.shown(TaskPane.chosen(500, textScale: 1.3, in: 1000), textScale: 1.3, in: 1000) == 500, "an open task leaves room for the board")

    let agent = try store.addAgent(projectID: web.id, name: "dev"), reusable = try store.addReusableAgent(name: "reviewer"), last = try store.addProject(name: "Last", key: "LAST")
    ui.projectID = last.id
    ui.show(reusable)
    check(ui.place == .reusableAgent(reusable.id) && ui.projectID == nil && UI(log: .disabled, defaults: defaults).projectID == last.id, "a reusable agent opens on its own, and the last project is remembered")
    ui.keepValidPlace(in: store)
    check(ui.place == .reusableAgent(reusable.id), "an open reusable agent stays open")
    try store.deleteAgent(reusable.id)
    ui.keepValidPlace(in: store)
    check(ui.projectID == last.id, "deleting the open reusable agent goes back to the last project")
    ui.show(agent)
    check(ui.projectID == web.id && ui.tab == .agents && ui.agentID == agent.id, "opening a project agent")

    check(Set([UI.Sheet.newProject, .renameProject(web), .newTask(.todo, specID: nil), .importSpecs([], projectID: web.id)].map(\.id)).count == 4, "windows are told apart")
    check(DataFolder.location(environment: ["SPECBOARD_DATA_DIR": "/x"]).path == "/x" && DataFolder.location(environment: [:]).path.hasSuffix("Application Support/Specboard"), "data folder")
    check(MCPSetup.command(appBundle: URL(fileURLWithPath: "/My Apps/it's.app")) == #"claude mcp add --scope user specboard -- '/My Apps/it'\''s.app/Contents/MacOS/specboard-mcp'"#, "the MCP setup command works with any folder name")
}

/// Forms while they are filled in.
@MainActor
func checkDrafts(in dir: URL) throws {
    let store = try Store(directory: dir.appendingPathComponent("drafts"))
    try store.addProject(name: "Web", key: "WEB")
    var draft = ProjectDraft()
    check(draft.keyProblem(in: store) == nil, "an empty form shows no problem")
    draft.name = " Web "
    draft.suggestKey(from: store)
    check(draft.trimmedName == "Web" && draft.key == "WEB2" && draft.keyProblem(in: store) == nil, "the key follows the name")
    draft.write(key: "web")
    draft.name = "Another"
    draft.suggestKey(from: store)
    check(draft.key == "WEB" && draft.keyProblem(in: store) == "The key WEB is already in use.", "a key that was written stays, and a taken one is reported")
    draft.write(key: "עברית")
    check(draft.key.isEmpty && draft.keyProblem(in: store) != nil, "a missing key is reported")

    func file(_ title: String, _ body: String? = "") -> SpecImport.File { .init(id: title, title: title, location: "", body: body, problem: body == nil ? "x" : nil) }
    var selection = ImportSelection(files: [file("new"), file("old"), file("bad", nil)], existingTitles: ["old"])
    check(selection.chosen.map(\.title) == ["new"], "new files start checked, existing ones don't")
    selection.choose(selection.files[1], true)
    selection.existingTitles = ["old", "new"]
    check(selection.chosen.map(\.title) == ["old"], "a choice stays when the project changes")
    selection.chooseAll(true)
    let all = selection.chosen.map(\.title)
    selection.chooseAll(false)
    check(all == ["new", "old"] && selection.chosen.isEmpty, "select all skips unreadable files; select none")

    var labels = LabelsDraft()
    let kept = "ui, עיצוב ,".indices.allSatisfy { let text = String("ui, עיצוב ,"[...$0]), written = labels.write(text); return labels.text(for: written) == text }
    check(kept && labels.write("ui, עיצוב ,") == ["ui", "עיצוב"] && labels.text(for: ["api", "x"]) == "api, x", "labels keep the typed text until they change elsewhere")
}

/// Hebrew and English on the right side.
@MainActor
func checkDirections() {
    check("שלום x\nhello".bidi == "\u{200F}שלום x\n\u{200E}hello" && "12".bidi == "\u{200E}12", "direction marks for each line")
    check("שלום".isolated == "\u{2067}שלום\u{2069}" && "hi".isolated == "\u{2066}hi\u{2069}", "text inside a sentence is isolated")
    check("let a = 1\n// הערה".codeBidi == "let a = 1\n\u{200E}// הערה", "code is marked only where it has Hebrew")
    let rows = MarkdownLayout.rows(of: "hello\nשלום\nעוד\n\n- one\n- שתיים\n\nend\n\n---\n```\nקוד\n```\n| שם |\n\n> 12")
    check(rows.map(\.block) == [.paragraph("hello"), .paragraph("שלום\nעוד"), .bullet(indent: 0, marker: "•", text: "one"), .bullet(indent: 0, marker: "•", text: "שתיים"),
        .paragraph("end"), .rule, .code("קוד"), .table([["שם"]]), .quote("12")], "Hebrew and English lines are separate paragraphs")
    check(rows.map(\.rtl) == [false, true, true, true, false, false, false, true, true], "a list keeps one side, code is left to right, the rest follows its text")
    check(MarkdownLayout.rows(of: "- a\n- b\n\n# x").map(\.rtl) == [false, false, false] && MarkdownLayout.rows(of: "").isEmpty, "an English document is left to right")
}

/// The Markdown editor, with text changing from both sides.
@MainActor
func checkEditor() {
    func inline(_ text: String) -> String { String(MarkdownLayout.inline(text).characters) }
    check(inline("ל-`POST /login`. **כן**\nrun `ls`") == "\u{200F}ל-\u{2066}POST /login\u{2069}. כן\n\u{200E}run ls" && inline("`קוד`") == "\u{200F}קוד" && inline("run `קוד` now") == "\u{200E}run \u{2067}קוד\u{2069} now" && inline("") == "\u{200F}", "code inside a sentence keeps its own direction")
    var saved = ""
    let editor = BidiEditor(text: Binding(get: { saved }, set: { saved = $0 }), label: "x"), coordinator = editor.makeCoordinator()
    let view = NSTextView(usingTextLayoutManager: false), undo = UndoManager()
    final class Delegate: NSObject, NSTextViewDelegate {
        let next: BidiEditor.Coordinator, undo: UndoManager
        init(_ next: BidiEditor.Coordinator, _ undo: UndoManager) { (self.next, self.undo) = (next, undo) }
        func textDidChange(_ n: Notification) { next.textDidChange(n) }
        func textViewDidChangeSelection(_ n: Notification) { next.textViewDidChangeSelection(n) }
        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool { next.textView(v, doCommandBy: s) }
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }
    let delegate = Delegate(coordinator, undo)
    view.delegate = delegate
    view.allowsUndo = true
    func type(_ text: String) { view.insertText(text, replacementRange: view.selectedRange()) }
    func style(at place: Int) -> NSParagraphStyle? { view.textStorage?.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle }
    func font(at place: Int) -> NSFont? { view.textStorage?.attribute(.font, at: place, effectiveRange: nil) as? NSFont }

    type("# כותרת\nhello\n```\nקוד\n```\n")
    let text = view.string as NSString
    check(saved == view.string, "typing is saved")
    check(style(at: 0)?.alignment == .right && style(at: 0)?.baseWritingDirection == .rightToLeft && style(at: text.range(of: "hello").location)?.alignment == .left
        && style(at: text.range(of: "קוד").location)?.baseWritingDirection == .leftToRight, "each line has its own side")
    check(font(at: 0)?.pointSize == 20 && font(at: text.range(of: "קוד").location)?.isFixedPitch == true && font(at: text.range(of: "hello").location)?.pointSize == 14, "headings and code look different")

    func pressReturn(after line: String) -> String {
        view.string = line
        view.setSelectedRange(NSRange(location: (line as NSString).length, length: 0))
        if !coordinator.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:))) { return "default" }
        return view.string
    }
    check(pressReturn(after: "- [x] א") == "- [x] א\n- [ ] " && pressReturn(after: "9. a") == "9. a\n10. " && pressReturn(after: "a\n- ") == "a\n" && pressReturn(after: "a") == "default", "Return continues and ends lists")
    view.string = "- a"
    view.setSelectedRange(NSRange(location: 0, length: 2))
    check(!coordinator.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:))) && !coordinator.textView(view, doCommandBy: #selector(NSResponder.insertTab(_:))), "other keys work as usual")

    /// Where the marked place (|) ends up when the text changes elsewhere.
    func caret(_ before: String, _ after: String) -> String {
        let place = (before as NSString).range(of: "|").location
        view.string = before.replacingOccurrences(of: "|", with: "")
        view.setSelectedRange(NSRange(location: place, length: 0))
        view.replaceChangedPart(with: after)
        return (view.string as NSString).replacingCharacters(in: view.selectedRange(), with: "|")
    }
    check(caret("one tw|o", "zero one two") == "zero one tw|o" && caret("on|e two", "one two three") == "on|e two three" && caret("one tw|o three", "one three") == "one t|hree"
        && caret("|", "חדש") == "|חדש" && caret("a|b", "") == "|", "an outside change keeps the caret in its place")
    check(caret("😀|", "😁") == "😁|" && caret("a😀b|", "a😁b") == "a😁b|" && saved == "a😁b", "an outside change never cuts an emoji")
    view.string = "one two"
    undo.removeAllActions()
    view.replaceChangedPart(with: "one 2 two")
    undo.undo()
    let undone = view.string
    undo.redo()
    check(undone == "one two" && view.string == "one 2 two" && saved == view.string, "an outside change can be undone")
}

/// The real windows, kept off screen: typing reaches the store, and outside changes reach the fields.
@MainActor
func checkWindows(in dir: URL) throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let suite = "specboard-check-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = try Store(directory: dir.appendingPathComponent("windows")), ui = UI(log: .disabled, defaults: defaults)
    func open(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 748), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environmentObject(store).environmentObject(ui))
        window.layoutIfNeeded()
        return window
    }
    func views<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] { view.map { ($0 as? T).map { [$0] } ?? $0.subviews.flatMap { views(type, in: $0) } } ?? [] }
    func field(_ prompt: String, in window: NSWindow) -> BidiField.Field? {
        var found: BidiField.Field?
        wait(3, until: { window.layoutIfNeeded(); found = views(BidiField.Field.self, in: window.contentView).first { $0.placeholderString == prompt }; return found != nil })
        // A field with autofocus takes the focus a moment after it appears.
        wait(0.1)
        return found
    }
    /// Types letter by letter, as a person does. False if the field stopped being edited on the way.
    @discardableResult
    func type(_ text: String, in field: BidiField.Field?) -> Bool {
        guard let field, let window = field.window else { return false }
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
        guard let editor = field.currentEditor() as? NSTextView else { return false }
        editor.moveToEndOfDocument(nil)
        for letter in text {
            guard field.currentEditor() === editor else { return false }
            editor.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
            wait(0.02)
        }
        return field.currentEditor() === editor
    }
    func pressReturn(in field: BidiField.Field?) -> Bool {
        guard let field, let editor = field.currentEditor() as? NSTextView else { return false }
        return field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false
    }

    let newProject = open(ProjectForm(existing: nil)), name = field("For example: Website redesign", in: newProject)
    newProject.makeFirstResponder(name)
    check(pressReturn(in: name) && store.projects.isEmpty, "an empty project name isn't accepted")
    func side(_ field: BidiField.Field?) -> NSTextAlignment? { (field?.currentEditor() as? NSTextView)?.alignment ?? field?.alignment }
    let stayed = type("אתר", in: name), hebrew = side(name)
    let editor = name?.currentEditor() as? NSTextView
    editor?.selectAll(nil)
    editor?.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
    let english = type("Web", in: name) ? side(name) : nil
    editor?.selectAll(nil)
    editor?.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
    check(stayed && hebrew == .right && english == .left && type("אתר Web", in: name) && name?.stringValue == "אתר Web", "a field changes side while typing, without losing a letter")
    wait(2, until: { views(NSTextField.self, in: newProject.contentView).contains { $0.stringValue == "WEB" } })
    newProject.makeFirstResponder(nil)
    check(name?.alignment == .right && name?.baseWritingDirection == .rightToLeft, "a Hebrew field stays on the right after typing")
    newProject.makeFirstResponder(name)
    check(pressReturn(in: name) && store.projects.map(\.name) == ["אתר Web"] && ui.projectID == store.projects.first?.id, "Return creates the project and opens it")
    guard let project = store.projects.first else { return }
    let rename = open(ProjectForm(existing: project)), newName = field("For example: Website redesign", in: rename)
    wait(2, until: { newName?.stringValue == "אתר Web" })
    type("2", in: newName)
    check(pressReturn(in: newName) && store.projects[0].name == "אתר Web2", "renaming a project")

    let newTask = open(NewTaskForm(status: .inProgress, specID: nil)), taskTitle = field("What needs to be done?", in: newTask)
    type("כפתור", in: taskTitle)
    check(pressReturn(in: taskTitle) && store.tasks.first?.title == "כפתור" && store.tasks.first?.status == .inProgress && ui.taskID == store.tasks.first?.id, "Return creates the task and opens it")
    guard let task = store.tasks.first else { return }

    let newAgent = open(AgentForm(purpose: .new(in: project))), agentName = field("For example: backend-developer", in: newAgent)
    type("admin", in: agentName)
    check(pressReturn(in: agentName) && store.agents.isEmpty, "a name that can't be used doesn't create an agent")
    type("2", in: agentName)
    check(pressReturn(in: agentName) && store.agents.map(\.name) == ["admin2"] && ui.tab == .agents && ui.agentID == store.agents.first?.id, "Return creates the agent and opens it")
    let renameAgent = open(AgentForm(purpose: .rename(store.agents[0]))), newAgentName = field("For example: backend-developer", in: renameAgent)
    wait(2, until: { newAgentName?.stringValue == "admin2" })
    type("ב", in: newAgentName)
    check(pressReturn(in: newAgentName) && store.agents.map(\.name) == ["admin2ב"], "renaming an agent")
    let newReusable = open(AgentForm(purpose: .newReusable(category: nil))), reusableName = field("For example: backend-developer", in: newReusable)
    type("reviewer", in: reusableName)
    check(pressReturn(in: reusableName) && store.reusableAgents.map(\.name) == ["reviewer"] && ui.place == .reusableAgent(store.reusableAgents[0].id), "Return creates a reusable agent and opens it")
    func answer(_ purpose: CategoryForm.Purpose, _ text: String) -> Bool {
        let form = open(CategoryForm(purpose: purpose)), name = field("For example: Development", in: form)
        if case .rename(let category) = purpose { wait(2, until: { name?.stringValue == category.name }) }
        form.makeFirstResponder(name)
        let editor = name?.currentEditor() as? NSTextView
        editor?.selectAll(nil)
        editor?.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
        return type(text, in: name) && pressReturn(in: name)
    }
    let first = store.reusableAgents[0], named = answer(.new(for: first), "Quality") && store.agentCategoryNames == ["Quality"]
    let inside = open(AgentForm(purpose: .newReusable(category: "Quality"))), insideName = field("For example: backend-developer", in: inside)
    type("tester", in: insideName)
    ui.isExpanded("Quality").wrappedValue = false
    let created = pressReturn(in: insideName) && store.reusableAgents.map(\.category) == ["Quality", "Quality"] && ui.isExpanded("Quality").wrappedValue
    check(named && created, "a new category starts with an agent, and another agent is created in it")
    check(answer(.rename(store.reusableAgents.byCategory[0]), "Checks") && store.reusableAgents.map(\.category) == ["Checks", "Checks"], "renaming a category renames it for all its agents")
    try store.deleteAgent(store.reusableAgents[1].id)
    ui.show(task)
    ui.tab = .board

    let main = open(RootView()), title = field("Title", in: main), labels = field("For example: design, research", in: main)
    check(type(" כניסה", in: title) && type("ui, עיצוב ,", in: labels), "typing in an open task never leaves the field")
    check(store.task(task.id)?.title == "כפתור כניסה" && store.task(task.id)?.labels == ["ui", "עיצוב"] && labels?.stringValue == "ui, עיצוב ,", "typing in an open task is saved")
    title?.stringValue = "a\nb"
    title.map { $0.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: $0)) }
    check(store.task(task.id)?.title == "a b", "a pasted title becomes one line")
    var outside = store.task(task.id)!
    (outside.title, outside.labels) = ("English", ["api"])
    try store.update(outside)
    check(wait(2, until: { main.layoutIfNeeded(); return title?.stringValue == "English" && labels?.stringValue == "api" }) && side(title) == .left, "an outside change shows in an open task")

    let savedMode = UserDefaults.standard.object(forKey: MarkdownMode.Place.task.key)
    defer { UserDefaults.standard.set(savedMode, forKey: MarkdownMode.Place.task.key) }
    func descriptionEditor() -> NSTextView? { views(NSTextView.self, in: main.contentView).first { $0.isEditable && !$0.isFieldEditor && $0.accessibilityLabel() == "Description" } }
    func show(_ mode: MarkdownMode) { UserDefaults.standard.set(mode.rawValue, forKey: MarkdownMode.Place.task.key) }
    show(.read)
    let hidden = wait(3, until: { main.layoutIfNeeded(); return descriptionEditor() == nil })
    show(.write)
    check(hidden && wait(3, until: { main.layoutIfNeeded(); return descriptionEditor() != nil }), "a task's description can be read or written")
    func paneWidth() -> CGFloat { title.map { $0.convert($0.bounds, to: nil).width } ?? 0 }
    ui.taskWidth = 330
    wait(0.3, until: { main.layoutIfNeeded(); return false })
    let narrow = paneWidth()
    ui.taskWidth = 450
    let widened = wait(3, until: { main.layoutIfNeeded(); return abs(paneWidth() - narrow - 120) < 1 })
    ui.isTaskFull = true
    let filled = wait(3, until: { main.layoutIfNeeded(); return paneWidth() > 800 })
    ui.isTaskFull = false
    check(widened && filled && wait(3, until: { main.layoutIfNeeded(); return abs(paneWidth() - narrow - 120) < 1 }) && title?.window === main, "an open task changes its width, fills the window and goes back")

    ui.taskSection = .comments
    func composer() -> NSTextView? { views(NSTextView.self, in: main.contentView).first { $0.isEditable && !$0.isFieldEditor && $0.accessibilityLabel() == "New comment" } }
    wait(3, until: { main.layoutIfNeeded(); return composer() != nil })
    composer()?.insertText("תגובה", replacementRange: NSRange(location: 0, length: 0))
    let second = try store.addTask(projectID: project.id, title: "אחרת")
    ui.show(second)
    check(wait(3, until: { main.layoutIfNeeded(); return composer()?.string == "" }), "each task has its own unsent comment")
    ui.show(store.task(task.id)!)
    check(wait(3, until: { main.layoutIfNeeded(); return composer()?.string == "תגובה" }), "an unsent comment isn't lost when another task is opened")
    ui.addComment(to: task, in: store)
    check(store.comments(on: task.id).map(\.body) == ["תגובה"] && store.comments[0].author == "admin" && wait(3, until: { main.layoutIfNeeded(); return composer()?.string == "" }), "a sent comment is the admin's and clears the editor")
    ui.commentDrafts[task.id] = " "
    ui.addComment(to: task, in: store)
    check(ui.errorMessage != nil && ui.commentDrafts[task.id] == " " && store.comments.count == 1, "a comment that isn't saved stays in the editor")
    (ui.errorMessage, ui.taskSection) = (nil, .log)
    wait(0.3, until: { main.layoutIfNeeded(); return false })
    ui.taskSection = .details

    let spec = try store.addSpec(projectID: project.id, title: "מפרט", body: "א")
    ui.show(spec)
    /// Chooses an item in the Link menu of the open spec or task. Returns the titles of all items.
    func chooseLink(_ title: String) -> [String] {
        var button: NSPopUpButton?
        wait(3, until: { main.layoutIfNeeded(); button = views(NSPopUpButton.self, in: main.contentView).first { $0.title == "Link" }; return button != nil })
        guard let button, let menu = button.menu else { return ["no menu"] }
        // SwiftUI fills the menu when it is about to open.
        let fill = Selector(("popUpButtonCell:willShowMenu:"))
        if let filler = menu.delegate as? NSObject, filler.responds(to: fill) { filler.perform(fill, with: button.cell, with: menu) }
        if let item = menu.items.firstIndex(where: { $0.title.contains(title) }) { menu.performActionForItem(at: item) }
        return menu.items.map(\.title)
    }
    let firstKey = store.key(for: task), secondKey = store.key(for: second)
    let offeredTasks = chooseLink(firstKey)
    _ = chooseLink(secondKey)
    check(wait(2, until: { store.tasks(linkedTo: spec.id).map(\.id) == [task.id, second.id] }), "a spec's Link menu links several existing tasks: \(offeredTasks)")
    _ = chooseLink(firstKey)
    check(wait(2, until: { store.tasks(linkedTo: spec.id).map(\.id) == [second.id] }), "choosing a linked task again unlinks only it")
    ui.show(store.task(task.id)!)
    let offeredSpecs = chooseLink("מפרט")
    check(wait(2, until: { store.tasks(linkedTo: spec.id).map(\.id) == [task.id, second.id] }), "a task's Link menu links it to a spec: \(offeredSpecs)")
    _ = chooseLink("מפרט")
    check(wait(2, until: { store.tasks(linkedTo: spec.id).map(\.id) == [second.id] }) && ui.errorMessage == nil, "and unlinks it")
    ui.show(store.spec(spec.id)!)
    var body: NSTextView?
    wait(3, until: { main.layoutIfNeeded(); body = views(NSTextView.self, in: main.contentView).first { $0.isEditable && !$0.isFieldEditor && $0.string == "א" }; return body != nil })
    body?.insertText("ב", replacementRange: NSRange(location: 1, length: 0))
    var edited = store.spec(spec.id)!
    check(edited.body == "אב", "typing in an open spec is saved")
    edited.body = "חדש אב"
    try store.update(edited)
    check(wait(2, until: { main.layoutIfNeeded(); return body?.string == "חדש אב" }), "an outside change shows in an open spec")

    let saved = UserDefaults.standard.object(forKey: TextSize.key)
    defer { UserDefaults.standard.set(saved, forKey: TextSize.key) }
    check(TextSize.larger(than: 100) == 115 && TextSize.smaller(than: 100) == 90 && TextSize.larger(than: 200) == 200 && TextSize.smaller(than: 80) == 80 && TextSize.larger(than: 101) == 115 && TextSize.scale(0) == 0.8, "the steps of the text size")
    func size(_ font: NSFont?) -> CGFloat { font?.pointSize ?? 0 }
    func resize(_ percent: Int) { TextSize.current = percent; wait(0.5, until: { main.layoutIfNeeded(); return false }) }
    resize(100)
    let specTitle = field("Spec name", in: main)
    main.makeFirstResponder(specTitle)
    type("A", in: specTitle)
    resize(200)
    let titleEditor = specTitle?.currentEditor() as? NSTextView
    check(size(body?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) == 28 && size(specTitle?.font) == 34 && body?.string == "חדש אב", "a larger text size changes the open texts")
    check(titleEditor != nil && size(titleEditor?.font) == 34 && type("B", in: specTitle) && store.spec(spec.id)?.title == "מפרטAB", "changing the text size doesn't interrupt typing")
    main.makeFirstResponder(body)
    body?.insertText("!", replacementRange: NSRange(location: 6, length: 0))
    check(size(body?.textStorage?.attribute(.font, at: 6, effectiveRange: nil) as? NSFont) == 28 && store.spec(spec.id)?.body == "חדש אב!", "new text has the chosen size")
    resize(100)
    check(size(body?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) == 14 && size(specTitle?.font) == 17, "and back to the normal size")

    let reviewer = store.reusableAgents[0]
    ui.show(reviewer)
    func instructions() -> NSTextView? { views(NSTextView.self, in: main.contentView).first { $0.isEditable && !$0.isFieldEditor && $0.accessibilityLabel() == "Agent instructions" } }
    wait(3, until: { main.layoutIfNeeded(); return instructions()?.string == reviewer.body })
    instructions()?.insertText("!", replacementRange: NSRange(location: 0, length: 0))
    check(store.agent(reviewer.id)?.body == "!" + reviewer.body, "typing in an open reusable agent is saved")
    try store.assignAgent(reviewer.id, to: project.id)
    (ui.projectID, ui.tab, ui.agentID) = (project.id, .agents, reviewer.id)
    check(wait(3, until: { main.layoutIfNeeded(); return instructions()?.string == "!" + reviewer.body }), "a project shows the reusable agents assigned to it")

    /// Opens the menu of a row by right-clicking its far end, chooses an item if asked to, and returns the titles of all items.
    func rightClick(row: Int, inTable index: Int, choose title: String? = nil) -> [String] {
        let tables = views(NSTableView.self, in: main.contentView).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        guard tables.indices.contains(index), tables[index].numberOfRows > row else { return ["no row, tables: \(tables.map(\.numberOfRows))"] }
        let table = tables[index], frame = table.rect(ofRow: row), point = table.convert(NSPoint(x: frame.maxX - 24, y: frame.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: main.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return [] }
        var view = main.contentView?.hitTest(main.contentView!.superview!.convert(point, from: nil)), menu: NSMenu?
        while let place = view, menu == nil { menu = place.menu(for: event); view = place.superview }
        guard let menu else { return ["no menu"] }
        menu.delegate?.menuNeedsUpdate?(menu)
        let titles = menu.items.map(\.title)
        if let title, let item = titles.firstIndex(of: title) { menu.performActionForItem(at: item) }
        return titles
    }
    func confirm(_ title: String) -> Bool {
        var button: NSButton?
        wait(3, until: { button = views(NSButton.self, in: main.attachedSheet?.contentView).first { $0.title == title }; return button != nil })
        button?.performClick(nil)
        return button != nil
    }
    let own = try store.addAgent(projectID: project.id, name: "own"), ownRow = store.agents(in: project.id).firstIndex { $0.id == own.id }!
    wait(3, until: { main.layoutIfNeeded(); return rightClick(row: ownRow, inTable: 1).contains("Make Reusable") })
    let offered = rightClick(row: ownRow, inTable: 1, choose: "Delete…"), kept = confirm("Cancel") && wait(3, until: { main.attachedSheet == nil }) && store.agent(own.id) != nil
    _ = rightClick(row: ownRow, inTable: 1, choose: "Delete…")
    check(offered.contains("Delete…") && kept && confirm("Delete Agent") && wait(3, until: { store.agent(own.id) == nil && main.attachedSheet == nil }), "right-clicking a project agent deletes it, after a confirmation")
    // Projects, the project, Reusable Agents, the category, the agent
    let shared = rightClick(row: 4, inTable: 0, choose: "Delete…")
    check(shared.contains("Category") && confirm("Delete Agent") && wait(3, until: { store.agent(reviewer.id) == nil }) && !store.agents(in: project.id).contains { $0.id == reviewer.id }, "right-clicking a reusable agent deletes it from all its projects")
    try store.deleteProject(project.id)
    check(wait(2, until: { main.layoutIfNeeded(); return ui.projectID == nil }) && ui.errorMessage == nil, "deleting everything that is open is harmless")

    for appearance in Appearance.allCases { appearance.apply(); check(NSApp.appearance?.name == [.system: nil, .light: .aqua, .dark: .darkAqua][appearance]!, "appearance: \(appearance.label)") }
}
