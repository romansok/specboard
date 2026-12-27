import API
import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

// In the macOS 27 SDK `@State` is a macro whose plugin ships only with full Xcode.
// The alias names the property wrapper itself, so Command Line Tools are enough to build.
typealias ViewState = SwiftUI.State

public struct SpecboardApp: App {
    @StateObject private var ui: UI
    @AppStorage("appearance") private var appearance = Appearance.dark
    private let store: Result<Store, Error>
    private let server: Server?
    private let log: Log

    public init() {
        let directory = DataFolder.location()
        let log = Log(directory: directory)
        self.log = log
        _ui = StateObject(wrappedValue: UI(log: log))
        Self.logLaunchAndQuit(log)
        let store = MainActor.assumeIsolated { Result { try Store(directory: directory, log: log) } }
        if case .failure(let error) = store { log.error("Can't open the data", error) }
        self.store = store
        server = MainActor.assumeIsolated {
            let server = (try? store.get()).map { Server(store: $0, log: log) }
            server?.start()
            return server
        }
    }

    private static func logLaunchAndQuit(_ log: Log) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        log.info("Specboard \(version) opened on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            log.info("Specboard closed")
            log.flush()
        }
    }

    public var body: some Scene {
        Window("Specboard", id: "main") {
            Group {
                switch store {
                case .success(let store):
                    RootView().environmentObject(store).environmentObject(ui)
                case .failure(let error):
                    ContentUnavailableView("Can't open your data", systemImage: "externaldrive.badge.xmark",
                                           description: Text(error.localizedDescription))
                }
            }
            .frame(minWidth: 900, minHeight: 560)
            .tint(Theme.blue)
            .onAppear { appearance.apply() }
            .onChange(of: appearance) { appearance.apply() }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Task") { ui.sheet = .newTask(.todo, specID: nil) }
                    .keyboardShortcut("n").disabled(ui.projectID == nil)
                Button("New Spec") { if let id = ui.projectID, let store = try? store.get() { ui.addSpec(to: id, in: store) } }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(ui.projectID == nil)
                Button("New Project Agent") { if let project = (try? store.get())?.project(ui.projectID) { ui.sheet = .agent(.new(in: project)) } }
                    .keyboardShortcut("a", modifiers: [.command, .shift]).disabled(ui.projectID == nil)
                Button("New Reusable Agent") { ui.sheet = .agent(.newReusable(category: nil)) }
                    .keyboardShortcut("a", modifiers: [.command, .option])
                Button("New Project") { ui.sheet = .newProject }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Import Specs…") { if let id = ui.projectID { ui.chooseSpecs(for: id) } }
                    .keyboardShortcut("i", modifiers: [.command, .shift]).disabled(ui.projectID == nil)
                Divider()
                Button("Back Up Data…") { backup() }
                Button("Show Data File in Finder") {
                    if let store = try? store.get() { NSWorkspace.shared.activateFileViewerSelecting([store.fileURL]) }
                }
            }
            CommandGroup(before: .toolbar) {
                Button("Board") { ui.tab = .board }.keyboardShortcut("1").disabled(ui.projectID == nil)
                Button("Specs") { ui.tab = .specs }.keyboardShortcut("2").disabled(ui.projectID == nil)
                Button("Agents") { ui.tab = .agents }.keyboardShortcut("3").disabled(ui.projectID == nil)
                Divider()
                TextSizeButtons()
                Divider()
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                }
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("CLAUDE.md Instructions…") { ui.sheet = .projectInstructions }
                Divider()
                Button("Open Log File", action: openLog)
            }
            CommandMenu("API") { if let server { APIMenu(server: server) } }
        }
    }

    private func openLog() {
        log.flush()
        guard let file = log.file, NSWorkspace.shared.open(file) else {
            ui.errorMessage = "The log file can't be opened."
            return
        }
    }

    private func backup() {
        guard let store = try? store.get() else { return }
        let panel = NSSavePanel()
        let day = Date().formatted(.iso8601.year().month().day())
        if let type = UTType(filenameExtension: "sqlite") { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = "Specboard \(day).sqlite"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ui.attempt(failure: "The backup failed") { try store.backup(to: url) }
    }
}

private struct APIMenu: View {
    @ObservedObject var server: Server

    var body: some View {
        switch server.state {
        case .starting: Text("Starting…")
        case .failed(let reason): Text("Not running: \(reason)")
        case .running(let url):
            Text("Running at \(url.absoluteString)")
            Divider()
            Button("Copy Address") { NSPasteboard.general.copy(url.absoluteString) }
            Button("Copy MCP Setup Command") { NSPasteboard.general.copy(MCPSetup.command(appBundle: Bundle.main.bundleURL)) }
            Button("Show Connection File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([server.connectionFile.location]) }
        }
    }
}

extension NSPasteboard {
    func copy(_ text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}

enum MCPSetup {
    /// Connects Claude Code, in every project, to the MCP server inside this copy of the app.
    static func command(appBundle: URL) -> String {
        let program = appBundle.appendingPathComponent("Contents/MacOS/specboard-mcp").path
        return "claude mcp add --scope user specboard -- '\(program.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
