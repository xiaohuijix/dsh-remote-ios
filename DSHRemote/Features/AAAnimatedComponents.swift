import SwiftUI
import WebKit

/// One offline document for the timeline and a separate one for the open drawer.
/// Only changed rows cross the bridge. Message text is passed as data, never as JS.
struct AAChatDocument: UIViewRepresentable {
    let rows: [AAChatRow]
    var loaded: Bool
    var running = false
    var sent: String?
    var origin: CGPoint
    var motion: AAMotionProfile
    var topInset: CGFloat
    var bottomInset: CGFloat
    var preview: String?
    var replay: Int
    var detail = false
    var jumpRequest = 0
    var onOpen: (String) -> Void = { _ in }
    var onDismissKeyboard: () -> Void = {}
    var onJumpVisibility: (Bool) -> Void = { _ in }
    @ScaledMetric(relativeTo: .body) private var pointSize: CGFloat = 17

    init(rows: [AAChatRow], loaded: Bool = true, running: Bool = false, sent: String? = nil,
         origin: CGPoint = .zero, motion: AAMotionProfile = AAMotionProfile(),
         topInset: CGFloat = 0, bottomInset: CGFloat = 0,
         preview: String? = nil, replay: Int = 0, detail: Bool = false, jumpRequest: Int = 0,
         onOpen: @escaping (String) -> Void = { _ in }, onDismissKeyboard: @escaping () -> Void = {},
         onJumpVisibility: @escaping (Bool) -> Void = { _ in }) {
        self.rows = rows
        self.loaded = loaded
        self.running = running
        self.sent = sent
        self.origin = origin
        self.motion = motion
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.preview = preview
        self.replay = replay
        self.detail = detail
        self.jumpRequest = jumpRequest
        self.onOpen = onOpen
        self.onDismissKeyboard = onDismissKeyboard
        self.onJumpVisibility = onJumpVisibility
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "chat")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.keyboardDismissMode = .interactive
        context.coordinator.load(web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "chat")
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: AAChatDocument
        private var ready = false
        private var previous: [String: AATimelineItem] = [:]
        private var previousOrder: [String] = []
        private var previousRunning = false
        private var previousSize: CGFloat = 0
        private var previousSent: String?
        private var previousInsets = CGSize.zero
        private var previousMotion: AAMotionProfile?
        private var previousScene: String?
        private var previousReplay = -1
        private var previousJump = 0
        private var queued = false

        init(_ parent: AAChatDocument) { self.parent = parent }

        func load(_ web: WKWebView) {
            ready = false
            previous.removeAll()
            previousSize = 0
            previousInsets = .zero
            previousReplay = -1
            previousMotion = nil
            previousJump = parent.jumpRequest
            parent.onJumpVisibility(false)
            if let page = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ChatWeb") {
                web.loadFileURL(page, allowingReadAccessTo: Bundle.main.bundleURL)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load(webView) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            update(webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .other, action.request.url?.isFileURL == true {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, let url = action.request.url,
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let value = message.body as? [String: Any] else { return }
            if let id = value["open"] as? String,
               let item = previous[id], item.type == "tool" || item.isThinking {
                parent.onOpen(id)
            } else if value["dismiss"] as? Bool == true {
                parent.onDismissKeyboard()
            } else if let visible = value["showJump"] as? Bool {
                parent.onJumpVisibility(visible)
            }
        }

        func update(_ web: WKWebView) {
            guard ready, !queued else { return }
            queued = true
            DispatchQueue.main.async { [weak self, weak web] in
                guard let self, let web else { return }
                self.queued = false
                self.flush(web)
            }
        }

        private func flush(_ web: WKWebView) {
            guard ready, parent.loaded else { return }
            if let preview = parent.preview {
                guard previousReplay != parent.replay || previousScene != preview || previousMotion != parent.motion else { return }
                previousScene = preview
                previousReplay = parent.replay
                previousMotion = parent.motion
                web.callAsyncJavaScript("window.previewChat(scene, timings)",
                                        arguments: ["scene": preview, "timings": parent.motion.webTimes],
                                        in: nil, in: .page, completionHandler: nil)
                return
            }
            // Resizing the input must not rebuild messages or restart their animations.
            let insets = CGSize(width: parent.topInset, height: parent.bottomInset)
            if insets != previousInsets {
                previousInsets = insets
                web.callAsyncJavaScript("window.chatInsets(topInset, bottomInset)",
                                        arguments: ["topInset": Double(parent.topInset),
                                                    "bottomInset": Double(parent.bottomInset)],
                                        in: nil, in: .page, completionHandler: nil)
            }
            if parent.jumpRequest != previousJump {
                previousJump = parent.jumpRequest
                web.evaluateJavaScript("window.chatJump()")
            }
            let order = parent.rows.map(\.id)
            let changes = parent.rows.compactMap { row -> [String: Any]? in
                if previous[row.id] == row.item { return nil }
                return self.payload(row)
            }
            guard !changes.isEmpty || previousOrder != order || previousRunning != parent.running ||
                  previousSize != parent.pointSize || previousSent != parent.sent || previousMotion != parent.motion else { return }
            previousMotion = parent.motion
            previous = Dictionary(parent.rows.map { ($0.id, $0.item) }, uniquingKeysWith: { _, last in last })
            previousOrder = order
            previousRunning = parent.running
            previousSize = parent.pointSize
            previousSent = parent.sent
            let payload: [String: Any] = [
                "timings": parent.motion.webTimes,
                "origin": ["x": Double(parent.origin.x), "y": Double(parent.origin.y)],
                "changes": changes, "order": order, "font": Double(parent.pointSize),
                "running": parent.running, "sent": parent.sent ?? "", "detail": parent.detail,
                "local": parent.rows.contains { $0.id == parent.sent && $0.item.isLocal }
            ]
            web.callAsyncJavaScript("window.enqueueChat(data)", arguments: ["data": payload],
                                    in: nil, in: .page, completionHandler: nil)
        }

        private func payload(_ row: AAChatRow) -> [String: Any] {
            let item = row.item
            let content = item.content
            var data: [String: Any] = ["id": row.id, "active": item.active]
            if item.isContextCompaction {
                data["kind"] = "status"
                data["text"] = item.displayText
            } else if item.type == "tool" {
                let input = content?["input"]
                let name = content?.string("toolName") ?? ""
                data["kind"] = "tool"
                data["title"] = item.toolTitle ?? "工具调用"
                data["error"] = content?["isError"]?.boolValue == true || item.status == "failed"
                data["summary"] = item.toolSummary
                if parent.detail {
                    data["input"] = input?.displayText ?? ""
                    let output = content?["output"]?.displayText ?? ""
                    let result = content?["result"]
                    let fragments = result?.arrayValue?.compactMap { $0.string("text") }.joined(separator: "\n") ?? ""
                    data["output"] = !output.isEmpty ? output : (!fragments.isEmpty ? fragments : result?.displayText ?? "")
                    data["terminal"] = item.isCommandTool || ["shell", "bash", "terminal", "exec", "powershell"].contains {
                        name.localizedCaseInsensitiveContains($0)
                    }
                }
            } else if item.isUser {
                data["kind"] = "user"
                data["text"] = content?.string("text") ?? content?.string("content") ?? ""
                data["files"] = content?["attachments"]?.arrayValue?.map {
                    $0.string("name") ?? $0.string("fileName") ?? $0.string("filename") ?? "附件"
                } ?? []
            } else {
                data["kind"] = item.isThinking ? "think" : (item.type == "system" ? "status" : "assistant")
                data["text"] = item.displayText
            }
            return data
        }
    }
}
