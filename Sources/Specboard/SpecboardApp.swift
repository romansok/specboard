import API
import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

// In the macOS 27 SDK `@State` is a macro whose plugin ships only with full Xcode.
// The alias names the property wrapper itself, so Command Line Tools are enough to build.
typealias ViewState = SwiftUI.State

@MainActor
final class UI: ObservableObject {
    enum Tab: Hashable { case board, specs }
    enum Sheet: Identifiable {
        case newProject, renameProject(Project), newItem(Status, specID: String?), importSpecs([URL], projectID: String)
        var id: String {
            switch self {
            case .newProject: "new-project"
            case .renameProject(let p): p.id
            case .newItem: "new-item"
            case .importSpecs: "import"
            }
        }
    }
    @Published var projectID: String? = UserDefaults.standard.string(forKey: "project") {
        didSet {
            guard projectID != oldValue else { return }
            UserDefaults.standard.set(projectID, forKey: "project")
            itemID = nil; specID = nil; search = ""
        }
    }
    @Published var tab = Tab.board
    @Published var itemID: String?
    @Published var specID: String?
    @Published var search = ""
    @Published var sheet: Sheet?
    @Published var errorMessage: String?
    let log: Log

    init(log: Log) { self.log = log }

    /// Makes a change the user asked for. A failure is shown instead of being swallowed.
    @discardableResult
    func attempt<T>(failure: String = "Your last change was not saved", _ work: () throws -> T) -> T? {
        do { return try work() } catch {
            errorMessage = "\(failure): \(error.localizedDescription)"
            log.error(failure, error)
            return nil
        }
    }

    /// Asks for files or folders, then opens the import window for review.
    func chooseSpecs(for projectID: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        panel.message = "Choose Markdown files, or a folder to import every .md file inside it."
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        sheet = .importSpecs(panel.urls, projectID: projectID)
    }
}

@main
struct SpecboardApp: App {
    @StateObject private var ui: UI
    @AppStorage("appearance") private var appearance = Appearance.dark
    private let store: Result<Store, Error>
    private let server: Server?
    private let log: Log

    init() {
        // SPECBOARD_DATA_DIR lets tests run without touching real data.
        let directory = ProcessInfo.processInfo.environment["SPECBOARD_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("Specboard")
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

    var body: some Scene {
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
                Button("New Task") { ui.sheet = .newItem(.todo, specID: nil) }
                    .keyboardShortcut("n").disabled(ui.projectID == nil)
                Button("New Spec") { newSpec() }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(ui.projectID == nil)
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
                Button("Board") { ui.tab = .board }.keyboardShortcut("1")
                Button("Specs") { ui.tab = .specs }.keyboardShortcut("2")
                Divider()
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                }
                Divider()
            }
            CommandGroup(replacing: .help) { Button("Open Log File", action: openLog) }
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

    private func newSpec() {
        guard let id = ui.projectID, let store = try? store.get(),
              let spec = ui.attempt({ try store.addSpec(projectID: id) }) else { return }
        ui.tab = .specs
        ui.search = ""
        ui.specID = spec.id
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
            Button("Copy Address") { copy(url.absoluteString) }
            Button("Show Connection File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([server.connectionFile]) }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
