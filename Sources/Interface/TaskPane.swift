import AppKit
import SwiftUI

/// How wide the open task is next to the board. The width is chosen by dragging its edge.
enum TaskPane {
    static let normalWidth: CGFloat = 330
    private static let narrowest: CGFloat = 280, roomForBoard: CGFloat = 240

    /// Like other panes, it grows with its text up to a point.
    private static func growth(_ textScale: CGFloat) -> CGFloat { min(textScale, 1.4) }

    /// The width on screen of a chosen width, which always leaves some of the board in view.
    static func shown(_ chosen: CGFloat, textScale: CGFloat, in total: CGFloat) -> CGFloat {
        max(narrowest, min(chosen * growth(textScale), total - roomForBoard)).rounded()
    }

    /// The choice that gives a width on screen.
    static func chosen(_ shown: CGFloat, textScale: CGFloat, in total: CGFloat) -> CGFloat {
        self.shown(shown, textScale: 1, in: total) / growth(textScale)
    }
}

/// The line between the board and the open task. Dragging it changes the task's width, and a double-click brings back the normal one.
struct TaskPaneEdge: View {
    @EnvironmentObject private var ui: UI
    @Environment(\.textScale) private var textScale
    /// The width of the board and the task together.
    let total: CGFloat
    @ViewState private var widthAtStart: CGFloat?

    private var width: CGFloat { TaskPane.shown(ui.taskWidth, textScale: textScale, in: total) }
    private func resize(to width: CGFloat) { ui.taskWidth = TaskPane.chosen(width, textScale: textScale, in: total) }

    var body: some View {
        Divider()
            // Wider than the line itself, so it is easy to catch.
            .overlay { Color.clear.frame(width: 10).contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active = phase { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
                }
                .onTapGesture(count: 2) { ui.taskWidth = TaskPane.normalWidth }
                // Measured in the window, since the line moves while it is dragged.
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = widthAtStart ?? width
                        widthAtStart = start
                        resize(to: start - drag.translation.width)
                    }
                    .onEnded { _ in widthAtStart = nil })
                .help("Drag to change the width. Double-click for the normal width.")
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Task width")
            .accessibilityValue("\(Int(width))")
            .accessibilityAdjustableAction { resize(to: width + ($0 == .increment ? 40 : -40)) }
    }
}
