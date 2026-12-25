// The app's screen: the page, inside the safe areas and above the keyboard.
//
// SPDX-License-Identifier: MIT
import UIKit
import WebKit

final class Screen: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let config: Config
    private var web: WKWebView!
    private var bridge: Bridge!
    private var isDark = true

    init(config: Config) {
        self.config = config
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { isDark ? .lightContent : .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        let conf = WKWebViewConfiguration()
        conf.setURLSchemeHandler(Files(policy: config.policy), forURLScheme: config.scheme)
        conf.allowsInlineMediaPlayback = true
        conf.allowsPictureInPictureMediaPlayback = false
        conf.mediaTypesRequiringUserActionForPlayback = []
        Self.loadMediaAtOnce(conf)
        conf.preferences.javaScriptCanOpenWindowsAutomatically = false
        conf.defaultWebpagePreferences.preferredContentMode = .mobile
        conf.websiteDataStore = .default()
        bridge = Bridge(screen: self, config: config)
        conf.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "shell")

        web = WKWebView(frame: .zero, configuration: conf)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsBackForwardNavigationGestures = false
        web.allowsLinkPreview = false
        if #available(iOS 16.4, *) { web.isInspectable = config.inspectable }
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: safe.topAnchor),
            web.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            // The safe area's bottom while no keyboard is open.
            web.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        paint(dark: true)

        // The gesture people use to go back; the page decides what it closes.
        let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(swiped))
        edge.edges = .left
        view.addGestureRecognizer(edge)
        web.scrollView.panGestureRecognizer.require(toFail: edge)

        load()
    }

    /// The page's videos load their pictures without waiting for a tap on each: a page inside an app
    /// has no one to surprise with a download. There is no public name for it; without it, a video
    /// shows nothing until it is played.
    private static func loadMediaAtOnce(_ conf: WKWebViewConfiguration) {
        guard conf.responds(to: NSSelectorFromString("_setMediaDataLoadsAutomatically:")) else { return }
        conf.setValue(true, forKey: "mediaDataLoadsAutomatically")
    }

    private func load() {
        guard let url = URL(string: "\(config.scheme)://localhost/index.html") else { return }
        web.load(URLRequest(url: url))
    }

    /// The colour behind the page (status bar and home indicator).
    func paint(dark: Bool) {
        isDark = dark
        let color = dark ? config.dark : config.light
        view.backgroundColor = color
        web.backgroundColor = color
        web.scrollView.backgroundColor = color
        web.underPageBackgroundColor = color
        setNeedsStatusBarAppearanceUpdate()
    }

    @objc private func swiped(_ g: UIScreenEdgePanGestureRecognizer) {
        guard g.state == .ended, g.translation(in: view).x > 60 || g.velocity(in: view).x > 600 else { return }
        web.evaluateJavaScript("window.shellBack && window.shellBack()", completionHandler: nil)
    }

    private func isOwn(_ url: URL) -> Bool { url.scheme == config.scheme && url.host == "localhost" }

    /// Other addresses open outside the app: only its own page has the bridge.
    private func openOutside(_ url: URL) {
        if url.scheme == "https" || url.scheme == "mailto" { UIApplication.shared.open(url) }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if isOwn(url) { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated { openOutside(url) }
        decisionHandler(.cancel)
    }

    /// The system closed the page (memory): opened again, with what was saved.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        bridge.cancelAll()
        load()
    }

    // MARK: - WKUIDelegate

    /// `target="_blank"`.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openOutside(url) }
        return nil
    }

    /// The system already asked the person for the camera and the microphone; the page's own
    /// question on top of that would be a second one.
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(origin.protocol == config.scheme && origin.host == "localhost" ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        top.present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        top.present(a, animated: true)
    }

    /// Where a dialog can be shown: over whatever is already open.
    var top: UIViewController {
        var c: UIViewController = self
        while let next = c.presentedViewController, !next.isBeingDismissed { c = next }
        return c
    }
}
