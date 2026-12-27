import AppKit
import SwiftUI

/// How large the text is, in percent. One choice for the whole app, made in the View menu and kept between launches.
enum TextSize {
    static let key = "textSize", normal = 100
    static let choices = [80, 90, 100, 115, 130, 150, 175, 200]

    /// Read when it is needed: a menu learns about a change only later, so it can't keep the size itself.
    static var current: Int {
        get { UserDefaults.standard.object(forKey: key) as? Int ?? normal }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func larger(than size: Int) -> Int { choices.first { $0 > size } ?? choices[choices.count - 1] }
    static func smaller(than size: Int) -> Int { choices.last { $0 < size } ?? choices[0] }
    static func scale(_ size: Int) -> CGFloat { CGFloat(min(max(size, choices[0]), choices[choices.count - 1])) / 100 }
}

private struct TextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// What the sizes of the text here are multiplied by. Dialogs stay at 1.
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

extension View {
    /// Follows the text size chosen in the View menu.
    func followsTextSize() -> some View { modifier(FollowsTextSize()) }
    /// A font that follows the text size. The sizes of macOS are 13 for body text and 12 for callouts.
    func textFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }
    /// For text in a list, which has its own font. At the normal size it stays the one macOS gives it.
    /// Goes on the text itself: the list overrides the font of a whole row.
    func listFont(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> some View { modifier(GrowingFont(size: size, weight: weight)) }
    /// The font of details that are less important than the body text.
    func calloutFont() -> some View { textFont(12) }
    /// For buttons with a border. macOS picks their font to fit their size, which also follows the text size.
    func buttonFont() -> some View { font(nil) }
    /// The width of a side pane, which grows with its text but leaves room for the rest of the window.
    func paneWidth(_ width: CGFloat) -> some View { modifier(PaneWidth(width: width)) }
}

private struct FollowsTextSize: ViewModifier {
    @AppStorage(TextSize.key) private var size = TextSize.normal
    func body(content: Content) -> some View {
        let scale = TextSize.scale(size)
        content.modifier(GrowingFont(size: 13, weight: .regular))
            .controlSize(scale >= 1.75 ? .extraLarge : scale >= 1.3 ? .large : .regular)
            .environment(\.textScale, scale)
    }
}

private struct GrowingFont: ViewModifier {
    @Environment(\.textScale) private var scale
    @Environment(\.font) private var normal
    let size: CGFloat, weight: Font.Weight
    func body(content: Content) -> some View {
        content.font(scale == 1 ? normal : .system(size: size * scale, weight: weight))
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let size: CGFloat, weight: Font.Weight, design: Font.Design
    func body(content: Content) -> some View { content.font(.system(size: size * scale, weight: weight, design: design)) }
}

private struct PaneWidth: ViewModifier {
    @Environment(\.textScale) private var scale
    let width: CGFloat
    func body(content: Content) -> some View { content.frame(width: width * min(scale, 1.4)) }
}

/// The items of the View menu that change the text size.
struct TextSizeButtons: View {
    var body: some View {
        Button("Zoom In") { TextSize.current = TextSize.larger(than: TextSize.current) }.keyboardShortcut("+")
        Button("Zoom Out") { TextSize.current = TextSize.smaller(than: TextSize.current) }.keyboardShortcut("-")
        Button("Actual Size") { TextSize.current = TextSize.normal }.keyboardShortcut("0")
    }
}

/// On most keyboards + is Shift-=, and people press Command-= to zoom in. A menu item can have only one shortcut.
struct ZoomInWithoutShift: View {
    var body: some View {
        Button("Zoom In") { TextSize.current = TextSize.larger(than: TextSize.current) }
            .keyboardShortcut("=").opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}
