import SwiftUI

/// A Mermaid diagram inside a formatted text. When it can't be drawn, its code is shown with the reason.
struct DiagramView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.textScale) private var textScale
    /// The last picture that worked. It stays while the code is being edited and is briefly invalid.
    @ViewState private var picture: NSImage?
    @ViewState private var problem: String?
    let source: String
    var renderer = DiagramRenderer.shared

    private struct Drawing: Hashable { let source: String, dark: Bool }

    var body: some View {
        let dark = colorScheme == .dark, picture = renderer.existing(source, dark: dark) ?? picture
        VStack(alignment: .leading, spacing: 8) {
            if let picture {
                DiagramPicture(picture: picture, scale: textScale)
                    .accessibilityElement().accessibilityLabel("Diagram").accessibilityValue(source)
            } else {
                CodeBlock(text: source)
            }
            if let problem { Text("This diagram can't be drawn. \(problem.isolated)").calloutFont().foregroundStyle(Theme.orange).environment(\.layoutDirection, .leftToRight) }
        }
        .task(id: Drawing(source: source, dark: dark)) { await draw(dark: dark) }
    }

    private func draw(dark: Bool) async {
        do {
            // While typing, wait for a pause.
            if picture != nil || problem != nil { try await Task.sleep(for: .milliseconds(300)) }
            let drawn = try await renderer.draw(source, dark: dark)
            guard !Task.isCancelled else { return }
            (picture, problem) = (drawn, nil)
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
    }
}

/// At the normal text size the whole diagram fits the width. Zooming in makes it larger, and then it scrolls.
private struct DiagramPicture: View {
    @ViewState private var available: CGFloat = 0
    let picture: NSImage
    let scale: CGFloat

    var body: some View {
        ScrollView(.horizontal) {
            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                .frame(width: min(picture.size.width, available) * scale)
                .frame(minWidth: available)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        .padding(12)
        .background(Theme.column, in: RoundedRectangle(cornerRadius: 6))
    }
}
