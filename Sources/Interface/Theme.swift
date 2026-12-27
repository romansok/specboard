import AppKit
import Core
import SwiftUI

/// Blue is the base, orange marks what needs attention. Every color has a light and a dark value.
enum Theme {
    static let blue = color(0x1F5FBF, 0x6BA6F5)
    static let orange = color(0xC2560A, 0xFFA552)
    /// For dots, icons and lines. Too light for text on white.
    static let brightOrange = color(0xF2841A, 0xFFA552)
    /// Filled buttons carry white text, so this orange stays deep in both modes.
    static let action = color(0xDB6410, 0xD05C0C)
    static let steel = color(0x5B7390, 0x93A9C4)
    static let gray = color(0x6B7078, 0x9DA3AD)
    static let sky = color(0x2A86C8, 0x62BCF0)
    static let red = color(0xC23030, 0xFF7B72)

    static let canvas = color(0xF4F7FC, 0x121A26)
    static let sidebar = color(0xDFE8F5, 0x182231)
    static let column = color(0xE6EDF8, 0x1A2535)
    static let card = color(0xFFFFFF, 0x263449)
    static let field = color(0xFFFFFF, 0x1A2535)
    static let page = color(0xFFFFFF, 0x161F2D)
    static let line = color(0xD0DBEB, 0x36475F)

    private static func color(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// The user's choice in the View menu.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Small rounded label.
struct Pill: View {
    let text: String
    let color: Color
    @Environment(\.backgroundProminence) private var prominence
    var body: some View {
        // On a highlighted list row the tint would be unreadable.
        let color = prominence == .increased ? Color.white : color
        Text(text).calloutFont().foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.13), in: Capsule())
    }
}

extension View {
    func boxedEditor() -> some View {
        background(Theme.field, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line))
    }
    func boxed() -> some View { padding(8).boxedEditor() }
}

extension Status {
    var color: Color {
        switch self {
        case .backlog: Theme.steel
        case .todo: Theme.sky
        case .inProgress: Theme.orange
        case .done: Theme.blue
        case .wontDo: Theme.gray
        }
    }
}

extension SpecStatus {
    var color: Color {
        switch self {
        case .draft: Theme.steel
        case .ready: Theme.orange
        case .implemented: Theme.blue
        }
    }
}

extension TaskType {
    var icon: String {
        switch self {
        case .task: "checkmark.square"
        case .feature: "star"
        case .bug: "ladybug"
        case .research: "magnifyingglass"
        }
    }
    var color: Color {
        switch self {
        case .task: Theme.blue
        case .feature: Theme.brightOrange
        case .bug: Theme.red
        case .research: Theme.sky
        }
    }
}

extension Priority {
    var color: Color {
        switch self {
        case .low, .medium: Theme.steel
        case .high: Theme.orange
        case .urgent: Theme.red
        }
    }
}

extension Agent.Scope {
    var label: String { isReusable ? "Reusable" : "Project" }
    var color: Color { isReusable ? Theme.orange : Theme.blue }
}

extension View {
    /// For menus and pickers with a text label: macOS keeps drawing the label in its old color after a change between light and dark.
    func redrawnWithAppearance() -> some View { modifier(RedrawnWithAppearance()) }
}

private struct RedrawnWithAppearance: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View { content.id(colorScheme) }
}
