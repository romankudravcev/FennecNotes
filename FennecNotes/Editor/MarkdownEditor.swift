import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Commands the toolbar sends into the editor.
@MainActor
final class EditorController: ObservableObject {
    fileprivate weak var webView: WKWebView?
    @Published var preview = false {
        didSet { call("window.fennec.setMode(\(preview ? "'preview'" : "'edit'"))") }
    }

    func wrap(_ before: String, _ after: String) { call("window.fennec.wrap(\(js(before)), \(js(after)))") }
    func linePrefix(_ prefix: String) { call("window.fennec.linePrefix(\(js(prefix)))") }
    func insert(_ text: String) { call("window.fennec.insert(\(js(text)))") }
    func focus() { call("window.fennec.focus()") }
    func undo() { call("window.fennec.undo()") }
    func redo() { call("window.fennec.redo()") }

    fileprivate func call(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }
}

/// JSON-encodes a Swift string into a JavaScript string literal.
func js(_ value: String) -> String {
    let data = (try? JSONEncoder().encode([value])) ?? Data("[\"\"]".utf8)
    let array = String(decoding: data, as: UTF8.self)
    return String(array.dropFirst().dropLast())
}

/// The web view the editor lives in. ⌘Z / ⇧⌘Z would otherwise be taken by the app's Edit menu
/// before they reach the editor, so they are routed to the editor's own undo history here.
final class EditorWebView: WKWebView {
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if window?.firstResponder === self || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true {
            if flags == .command, key == "z" { onUndo?(); return true }
            if flags == [.command, .shift], key == "z" { onRedo?(); return true }
            if flags == .command, key == "y" { onRedo?(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Serves the open meeting's images (`images/…`) to the editor as `fennec-asset:///images/…`.
/// Only files inside the meeting folder are served.
final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
    var baseURL: URL?

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let base = baseURL?.standardizedFileURL, let url = task.request.url else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let relative = url.path.removingPercentEncoding?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        let file = base.appending(path: relative).standardizedFileURL
        guard file.path.hasPrefix(base.path + "/"), let data = try? FileIO.read(file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// The CodeMirror markdown editor (bundled, offline) hosted in a WKWebView.
struct MarkdownEditor: NSViewRepresentable {
    var text: String
    var theme: Theme
    var controller: EditorController
    /// The meeting folder; images are stored in its `images` folder.
    var assetFolder: URL?
    var onChange: (String) -> Void
    var onLink: (URL) -> Void
    var onRegenerate: () -> Void = {}
    /// Saves a pasted or dropped image and returns its path relative to the meeting folder.
    var onImage: (Data, String) -> String? = { _, _ in nil }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The editor's own texts in the app's language; editor.js reads them as `window.fennecText`.
    private static var textScript: String {
        let keys = ["automatisch", "Neu erzeugen", "Bild nicht gefunden: ", "Notizen schreiben … Markdown wird unterstützt."]
        let texts = [
            String(localized: "automatisch"),
            String(localized: "Neu erzeugen"),
            String(localized: "Bild nicht gefunden: "),
            String(localized: "Notizen schreiben … Markdown wird unterstützt."),
        ]
        let entries = zip(keys, texts).map { "\(js($0)): \(js($1))" }.joined(separator: ", ")
        let language = Bundle.main.preferredLocalizations.first ?? "de"
        return "window.fennecText = {\(entries)}; document.documentElement.lang = \(js(language));"
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "fennec")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.textScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.setURLSchemeHandler(context.coordinator.assets, forURLScheme: "fennec-asset")
        context.coordinator.assets.baseURL = assetFolder
        let webView = EditorWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        let controller = self.controller
        webView.onUndo = { [weak controller] in controller?.undo() }
        webView.onRedo = { [weak controller] in controller?.redo() }
        context.coordinator.webView = webView
        controller.webView = webView
        if let page = Bundle.main.url(forResource: "editor", withExtension: "html") {
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.assets.baseURL = assetFolder
        controller.webView = webView
        context.coordinator.push(text: text, theme: theme)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "fennec")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: MarkdownEditor
        weak var webView: WKWebView?
        let assets = AssetSchemeHandler()
        private var ready = false
        private var lastSentText: String?
        private var lastEditorText: String?
        private var lastThemeID: String?

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func push(text: String, theme: Theme) {
            guard ready, let webView else { return }
            if theme.id != lastThemeID || theme.isCustom {
                lastThemeID = theme.id
                let vars = (try? JSONSerialization.data(withJSONObject: theme.cssVariables)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                webView.evaluateJavaScript("window.fennec.setTheme(\(vars))", completionHandler: nil)
            }
            // Only push text that did not come from the editor itself (e.g. another meeting, a sync update, a filled template).
            if text != lastSentText && text != lastEditorText {
                lastSentText = text
                webView.evaluateJavaScript("window.fennec.setContent(\(js(text)))", completionHandler: nil)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                ready = true
                lastThemeID = nil
                lastSentText = nil
                push(text: parent.text, theme: parent.theme)
                if parent.controller.preview { parent.controller.call("window.fennec.setMode('preview')") }
            case "change":
                guard let text = body["text"] as? String else { return }
                lastEditorText = text
                lastSentText = text
                parent.onChange(text)
            case "regenerate":
                parent.onRegenerate()
            case "link":
                if let href = body["href"] as? String, let url = URL(string: href) { parent.onLink(url) }
            case "image":
                guard let id = (body["id"] as? NSNumber)?.intValue, let base64 = body["data"] as? String,
                      let data = Data(base64Encoded: base64) else { return }
                let mime = body["mime"] as? String ?? "image/png"
                let ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? "png"
                let alt = ((body["name"] as? String) ?? "").replacingOccurrences(of: "." + ext, with: "")
                if let path = parent.onImage(data, ext) {
                    webView?.evaluateJavaScript("window.fennec.imageSaved(\(id), \(js(path)), \(js(alt)))", completionHandler: nil)
                }
            default:
                break
            }
        }
    }
}
