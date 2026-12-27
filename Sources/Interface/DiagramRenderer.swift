import AppKit
import Core
import SwiftUI
import WebKit

/// Draws Mermaid diagrams as pictures that stay sharp at any size, with the copy of Mermaid inside the app.
/// Mermaid needs a web page, so there is one, never shown. It can't reach the network.
@MainActor
final class DiagramRenderer: NSObject, WKNavigationDelegate {
    static let shared = DiagramRenderer(script: Bundle.main.url(forResource: "mermaid.min", withExtension: "js", subdirectory: "mermaid"))

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private let script: URL?
    private let drawn = NSCache<NSString, NSImage>()
    private var page: WKWebView?
    private var opening: CheckedContinuation<Void, Error>?
    private var last: Task<NSImage, Error>?

    /// - Parameter script: The file `mermaid.min.js`.
    init(script: URL?) {
        self.script = script
        drawn.countLimit = 200
    }

    /// The picture, if this diagram was already drawn.
    func existing(_ source: String, dark: Bool) -> NSImage? { drawn.object(forKey: Self.key(source, dark)) }

    /// Diagrams are drawn one at a time, because they share the page.
    func draw(_ source: String, dark: Bool) async throws -> NSImage {
        let previous = last
        let task = Task {
            _ = await previous?.result
            if let picture = existing(source, dark: dark) { return picture }
            let picture = try await drawNow(source, dark: dark)
            drawn.setObject(picture, forKey: Self.key(source, dark))
            return picture
        }
        last = task
        return try await task.value
    }

    private static func key(_ source: String, _ dark: Bool) -> NSString { "\(dark)\n\(source)" as NSString }

    private func drawNow(_ source: String, dark: Bool) async throws -> NSImage {
        let page = try await openPage()
        let lines = try await run(Self.drawing, ["source": source, "colors": Self.colors(dark: dark), "dark": dark], in: page) as? [String] ?? []
        let result = try await run(Self.directing, ["rtl": lines.map { Markdown.isRTL($0) ?? false }], in: page)
        // A page of a PDF can't be larger, and the rest would be cut off.
        guard let size = result as? [Double], size.count == 2, size.allSatisfy({ $0 > 0 && $0 <= 14_400 }) else { throw Failure(errorDescription: "It is empty or too large.") }
        let area = WKPDFConfiguration()
        area.rect = CGRect(x: 0, y: 0, width: size[0], height: size[1])
        page.setFrameSize(area.rect!.size)
        guard let picture = NSImage(data: try await page.pdf(configuration: area)) else { throw Failure(errorDescription: "The picture can't be read.") }
        return picture
    }

    private func run(_ code: String, _ arguments: [String: Any], in page: WKWebView) async throws -> Any? {
        do {
            return try await page.callAsyncJavaScript(code, arguments: arguments, contentWorld: .defaultClient)
        } catch {
            // The first line says what is wrong and where. The rest repeats the code.
            let reason = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw Failure(errorDescription: reason?.replacingOccurrences(of: "MermaidError: ", with: "").components(separatedBy: "\n").first ?? error.localizedDescription)
        }
    }

    /// Draws the diagram and returns its lines of text. `strict` keeps scripts and links in a diagram from doing anything.
    /// Every line gets its own element: as parts of one element, lines in Hebrew trade words with each other.
    private static let drawing = """
        mermaid.initialize({
            startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true, fontFamily: '-apple-system, sans-serif',
            theme: 'base', themeVariables: { darkMode: dark, fontSize: '14px', ...colors },
        });
        const { svg } = await mermaid.render('diagram', source);
        const box = document.getElementById('box');
        box.innerHTML = svg;
        for (const text of box.querySelectorAll('text')) {
            const lines = [...text.children];
            if (lines.length < 2 || !lines.every(line => line.hasAttribute('x') && line.hasAttribute('y'))) continue;
            for (const line of lines) {
                const own = text.cloneNode(false);
                own.append(line);
                text.before(own);
            }
            text.remove();
        }
        return [...box.querySelectorAll('text')].map(text => text.textContent);
        """

    /// Gives each line its direction, without moving it, and returns the size of the picture.
    private static let directing = """
        document.querySelectorAll('#box text').forEach((text, line) => {
            if (!rtl[line]) return;
            const anchor = getComputedStyle(text).textAnchor;
            text.setAttribute('direction', 'rtl');
            // Where a line starts and ends is also counted from its direction.
            if (anchor !== 'middle') text.style.textAnchor = anchor === 'end' ? 'start' : 'end';
        });
        const picture = document.querySelector('#box svg'), { width, height } = picture.viewBox.baseVal;
        picture.style.maxWidth = 'none';
        picture.setAttribute('width', width);
        picture.setAttribute('height', height);
        return [Math.ceil(width), Math.ceil(height)];
        """

    /// For parts that differ only by color, such as slices of a pie. White text is readable on all of them.
    private static let palette = ["#3D7BD9", "#C96A1E", "#2B88AB", "#66799A", "#A8577E", "#4C8C52", "#8A6FC4", "#97741F"]

    private static func colors(dark: Bool) -> [String: String] {
        let colors: [String: Color] = [
            "background": Theme.page, "primaryColor": Theme.card, "primaryBorderColor": Theme.blue, "secondaryColor": Theme.column, "tertiaryColor": Theme.canvas,
            "lineColor": Theme.steel, "noteBkgColor": Theme.column, "noteBorderColor": Theme.brightOrange, "edgeLabelBackground": Theme.column,
            "pieStrokeColor": Theme.column, "pieOuterStrokeColor": Theme.column,
        ]
        let text = dark ? "#E8EDF5" : "#1C2430"
        var values = ["primaryTextColor": text, "secondaryTextColor": text, "tertiaryTextColor": text, "textColor": text, "noteTextColor": text,
                      "pieSectionTextColor": "#FFFFFF", "pieOpacity": "1"]
        for number in 0..<12 {
            let color = palette[number % palette.count]
            values["pie\(number + 1)"] = color
            (values["cScale\(number)"], values["cScaleLabel\(number)"]) = (color, "#FFFFFF")
            (values["git\(number)"], values["gitBranchLabel\(number)"]) = (color, "#FFFFFF")
        }
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            for (name, color) in colors {
                guard let color = NSColor(color).usingColorSpace(.sRGB) else { continue }
                values[name] = String(format: "#%02X%02X%02X", Int(color.redComponent * 255 + 0.5), Int(color.greenComponent * 255 + 0.5), Int(color.blueComponent * 255 + 0.5))
            }
        }
        return values
    }

    // MARK: The page

    private func openPage() async throws -> WKWebView {
        if let page { return page }
        guard let script, let code = try? String(contentsOf: script, encoding: .utf8) else { throw Failure(errorDescription: "This copy of the app has no Mermaid.") }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: code, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        view.navigationDelegate = self
        view.setValue(false, forKey: "drawsBackground")
        try await withCheckedThrowingContinuation { (opened: CheckedContinuation<Void, Error>) in
            opening = opened
            view.loadHTMLString("""
                <!DOCTYPE html><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:">
                <style>html, body { margin: 0; background: transparent; } svg { display: block; }</style><div id="box"></div>
                """, baseURL: nil)
        }
        page = view
        return view
    }

    private func opened(_ result: Result<Void, Error>) {
        opening?.resume(with: result)
        opening = nil
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { opened(.success(())) }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { opened(.failure(error)) }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { opened(.failure(error)) }

    /// Only the empty page itself may load.
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    /// The next diagram gets a new page.
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        page = nil
        opened(.failure(Failure(errorDescription: "Drawing stopped unexpectedly.")))
    }
}
