#if canImport(UIKit)
import UIKit
import WebKit
import os

let log = Logger(subsystem: "ai.cxone.sdk", category: "chat")

/// The one WKWebView per process. It loads at configure time and stays alive (parked, invisible,
/// in the key window) while the chat is dismissed, so the socket and unread count stay live.
@MainActor
final class ChatSession: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let bridge: Bridge
    let webView: WKWebView
    private(set) var loadFailed = false
    private weak var host: ChatViewController?
    private let widgetToken: String
    private let apiBase: URL
    private let hostOrigin: String?

    init(widgetToken: String, hostOrigin: String?, widgetBase: URL, apiBase: URL) {
        self.widgetToken = widgetToken
        self.hostOrigin = hostOrigin
        self.apiBase = apiBase
        bridge = Bridge(widgetBase: widgetBase, store: VisitorStore())
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.configuration.userContentController.add(self, name: "cxone")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        bridge.deliver = { [weak self] message in
            // Passed as an argument, never spliced into the script source.
            self?.webView.callAsyncJavaScript("window.postMessage(m, '*')", arguments: ["m": message],
                                              in: nil, in: .page, completionHandler: nil)
        }
        bridge.onReady = { [weak self] in self?.host?.render() }
        bridge.onClose = { [weak self] in self?.host?.close() }
        bridge.onUnreadChange = { Cxone.unreadCountChanged($0) }
        bridge.onPushRegister = { [weak self] visitor, token in
            self?.post("/widget/push-devices", visitor: visitor, body: ["token": token, "platform": "IOS"])
        }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didEnterBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(willEnterForeground),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(park),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        load()
        park()
    }

    func load() {
        loadFailed = false
        let language = String((Bundle.main.preferredLocalizations.first ?? "en").prefix(2))
        let url = Bridge.frameURL(widgetBase: bridge.widgetBase, widgetToken: widgetToken,
                                  visitorToken: bridge.store.tokenOrCreate(), apiBase: apiBase,
                                  language: language, hostOrigin: hostOrigin)
        webView.load(URLRequest(url: url))
        #if DEBUG
        log.debug("loading chat frame (vt \(Self.short(self.bridge.store.token), privacy: .public))")
        #endif
        host?.render()
    }

    func logout() {
        // The old user must stop receiving pushes on this device.
        if let token = bridge.pushToken, let visitor = bridge.store.token {
            post("/widget/push-devices/unregister", visitor: visitor, body: ["token": token])
        }
        bridge.store.token = nil
        bridge.frameWillReload(clearUser: true)
        load()
    }

    private func post(_ path: String, visitor: String, body: [String: String]) {
        var request = URLRequest(url: apiBase.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(widgetToken, forHTTPHeaderField: "x-widget-token")
        request.setValue(visitor, forHTTPHeaderField: "x-visitor-token")
        if let hostOrigin { request.setValue(hostOrigin, forHTTPHeaderField: "x-host-origin") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error != nil || !(200..<300).contains(status) {
                log.error("\(path, privacy: .public) failed: HTTP \(status)")
            }
        }.resume()
    }

    func tearDown() {
        NotificationCenter.default.removeObserver(self)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "cxone")
        webView.removeFromSuperview()
    }

    // MARK: Hosting

    func attach(to controller: ChatViewController, in container: UIView) {
        host = controller
        webView.alpha = 1
        webView.isUserInteractionEnabled = true
        webView.accessibilityElementsHidden = false
        webView.frame = container.bounds
        container.addSubview(webView)
    }

    func detach(from controller: ChatViewController) {
        guard host === controller else { return }
        host = nil
        park()
    }

    /// Keeps the web view in the window hierarchy but invisible, so WebKit keeps it running.
    @objc func park() {
        guard host == nil, let window = Cxone.keyWindow() else { return }
        webView.alpha = 0
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.frame = window.bounds
        if webView.superview !== window { window.insertSubview(webView, at: 0) }
    }

    @objc private func didEnterBackground() { bridge.reportVisibility(false) }
    @objc private func willEnterForeground() { bridge.reportVisibility(bridge.isOpen) }

    // MARK: WebKit

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        #if DEBUG
        let tokenBefore = bridge.store.token
        #endif
        guard bridge.receive(message.body, scheme: origin.protocol, host: origin.host, port: origin.port) else {
            return log.error("Ignored a bridge message from \(origin.protocol, privacy: .public)://\(origin.host, privacy: .public)")
        }
        #if DEBUG
        let type = (message.body as? String)?.split(separator: ":").dropFirst().first.map(String.init) ?? "?"
        log.debug("frame -> native: \(type, privacy: .public)")
        if type == "session" {
            let replaced = tokenBefore != bridge.store.token
            log.debug("session: Keychain visitor token \(replaced ? "replaced" : "already current", privacy: .public) (\(Self.short(self.bridge.store.token), privacy: .public))")
        }
        #endif
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        if !isMainFrame || url.scheme == "about" || isWidget(url) { return .allow }
        openExternally(url)
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openExternally(url) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        bridge.frameWillReload(clearUser: false)
        load()
    }

    private func loadFailed(_ error: Error) {
        log.error("Chat frame failed to load: \(error.localizedDescription, privacy: .public)")
        bridge.frameWillReload(clearUser: false)
        loadFailed = true
        host?.render()
    }

    #if DEBUG
    private static func short(_ token: String?) -> String { token.map { String($0.prefix(8)) + "…" } ?? "none" }
    #endif

    private func isWidget(_ url: URL) -> Bool {
        Bridge.isSameOrigin(scheme: url.scheme ?? "", host: url.host ?? "", port: url.port ?? 0, as: bridge.widgetBase)
    }

    private func openExternally(_ url: URL) {
        guard ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url)
    }
}
#endif
