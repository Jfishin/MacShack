import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WebKit

// Heroic Games Launcher's own screens in MacShack: its React page (the heroic-kit download's root) in a full-screen web
// view, talking to Heroic's backend on Node through ShackHeroic (heroic-kit/README.md, "The page", says what crosses).
// The kit is GPL and a separate download: its IPC bridge and its preload are read from the kit folder at run time and
// injected as scripts, and none of it is compiled into MacShack.
struct HeroicView: UIViewControllerRepresentable {
    let kit: URL     // the unpacked kit
    let node: URL    // nodejs.org's node binary, prepared and signed here before Heroic starts (ShackNodePrepare)
    let close: (String?) -> Void   // Heroic's view is done; with a message when Heroic did not start or ended badly

    func makeUIViewController(context: Context) -> HeroicController { HeroicController(kit: kit, node: node, close: close) }
    func updateUIViewController(_ controller: HeroicController, context: Context) {}
}

final class HeroicController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private let kit: URL
    private let nodeBinary: URL
    private let close: (String?) -> Void
    private let heroic = ShackHeroic.shared()
    private var web: WKWebView!
    private var webviews: [Int: HeroicWebview] = [:]
    private var stores: [String: WKWebsiteDataStore] = [:]
    private let status = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var finished = false
    // Console Mode, Heroic's controller screens, from the start (Heroic's own --console asks for it, but its page loads here).
    private static let page = URL(string: "heroic-app://app/index.html#/console")!
    // Heroic's backend asks for its page within this many seconds of Node's start, or the start counts as failed.
    private static let pageWait: TimeInterval = 90
    static let notStarted = "Heroic Games Launcher did not finish starting. Restart MacShack to try again. Documents/Logs/heroic.log says why."
    private var pageLoaded = false

    init(kit: URL, node: URL, close: @escaping (String?) -> Void) {
        self.kit = kit
        self.nodeBinary = node
        self.close = close
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let config = WKWebViewConfiguration()
        let content = config.userContentController
        // What only MacShack knows, for MacShack Play's settings in a Windows game's Heroic settings (the kit's
        // macshack/play-options.ts): this screen's sizes and rate, the same facts Steam's Compatibility panel gets.
        // The view has no window yet, so the screen is the app's scene's; without one the page offers Steam's fixed
        // sizes and 60 Hz, as Steam's panel does with no facts.
        if let screen = ShackDeviceScene()?.screen {
            let facts = ShackSteamWebFacts(screen.bounds.size, screen.scale, screen.maximumFramesPerSecond)
            content.addUserScript(WKUserScript(source: "window.macshackPlayFacts = \(facts);", injectionTime: .atDocumentStart,
                                               forMainFrameOnly: true))
        }
        // The kit's bridge first, then its build of Heroic's preload, as Electron runs a preload before the page.
        for name in ["heroic-bridge.js", "preload.js"] {
            guard let source = try? String(contentsOf: kit.appendingPathComponent("macshack/\(name)"), encoding: .utf8) else {
                return fail("The Heroic kit has no macshack/\(name).")
            }
            content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        content.addUserScript(WKUserScript(source: HeroicPads.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.add(WeakScriptHandler(self), name: "heroic")
        config.setURLSchemeHandler(HeroicKitFiles(root: kit, stores: URL(fileURLWithPath: heroic.home)
            .appendingPathComponent("Library/Application Support/heroic")), forURLScheme: "heroic-app")
        let forward = HeroicProtocolForward(heroic: heroic)
        config.setURLSchemeHandler(forward, forURLScheme: "heroic")
        config.setURLSchemeHandler(forward, forURLScheme: "imagecache")
        config.websiteDataStore = .default()   // Heroic's localStorage and sessionStorage persist, as in Electron
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: config)
        #if DEBUG
        web.isInspectable = true   // Safari's Web Inspector, for Heroic's page and its console
        #endif
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = self
        web.uiDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        // Edge to edge: Heroic's page runs under an iPhone's rounded corners and notch, and the kit's build of Heroic
        // keeps its controls clear of them with the page's safe-area insets (viewport-fit=cover, env(safe-area-inset-*)),
        // so its backgrounds reach the screen's edges as a native app's do.
        fill(view)

        status.text = "Starting Heroic…"
        status.textColor = .lightGray
        spinner.color = .lightGray
        spinner.startAnimating()
        // A way out while Heroic starts: back to MacShack's first screen.
        let cancel = UIButton(configuration: .gray(), primaryAction: UIAction(title: "Cancel") { [weak self] _ in
            self?.finish(self?.startedNode == true ? HeroicKit.cancelled : nil)
        })
        // Centred, each at its own size: with the stack's default fill alignment nothing set the stack's width, so the
        // label could come out as narrow as the button and was cut to "Startin…". A longer message wraps instead.
        status.numberOfLines = 0
        status.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, status, cancel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor), stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48)
        ])

        heroic.toPage = { [weak self] message in self?.deliver(message) }
        heroic.hostCall = { [weak self] method, params in self?.hostCall(method, params) }
        heroic.onEnded = { [weak self] code in self?.finish(code == 0 ? nil : "Heroic ended (status \(code)). Documents/Logs/heroic.log says why.") }
        // Heroic's page loads when its backend is ready for the page's first calls.
        heroic.onPageLoad = { [weak self] in
            self?.pageLoaded = true
            self?.web.load(URLRequest(url: Self.page))
        }
        start()
    }

    private func fill(_ area: UIView) {
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: area.leadingAnchor), web.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            web.topAnchor.constraint(equalTo: area.topAnchor), web.bottomAnchor.constraint(equalTo: area.bottomAnchor)
        ])
    }

    // MARK: A TV or monitor (HeroicScreen.swift)

    private weak var display: UIView?
    private var stayHere = false   // the player's choice, to type or sign in
    private let pads = HeroicPads()
    private lazy var trackpad: HeroicTrackpad = HeroicTrackpad(here: { [weak self] in self?.use(here: true) }, click: { [weak self] in
        self?.script(HeroicTrackpad.clickScript, at: $0)
    }, scroll: { [weak self] in self?.script(HeroicTrackpad.scrollScript, at: $0, by: $1) }, key: { [weak self] in
        self?.script(HeroicTrackpad.keyScript, at: self?.trackpad.at ?? .zero, typing: $0)
    })
    private lazy var back = UIButton(configuration: .gray(), primaryAction: UIAction(title: "Show on Connected Screen") { [weak self] _ in self?.use(here: false) })

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !finished else { return }
        ScreenPointer.group = WindowsSetup.group
        PlayDisplayStart(self) { [weak self] view in
            self?.display = view
            self?.placeWeb()
        }
    }
    private func use(here: Bool) { stayHere = here; placeWeb() }
    private func placeWeb() {
        guard let web, !finished else { return }
        let there = stayHere ? nil : display
        web.removeFromSuperview()   // its constraints go too
        trackpad.removeFromSuperview()
        ScreenPointer.hide()
        back.removeFromSuperview()
        if let there {
            there.addSubview(web)
            fill(there)
            trackpad.put(CGPoint(x: there.bounds.midX, y: there.bounds.midY))
            trackpad.frame = view.bounds
            trackpad.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(trackpad, at: 0)   // Cancel and the start's text stay above
            pads.start(web)
        } else {
            view.insertSubview(web, at: 0)
            fill(view)
            pads.stop()
            if display != nil {
                back.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(back)
                NSLayoutConstraint.activate([back.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                             back.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)])
            }
        }
        tellScreenZoom()
    }
    // A TV or monitor is read from further away: the page is laid out as on a 1080-line one, whatever its points are. By the
    // page's viewport, which WebKit scales to the view: pageZoom above 1 magnified the page and left its width (iPad, 12-26).
    // ponytail: a store's own page over it stays at 1.
    private var screenZoom: CGFloat { web.superview === display ? max(1, (display?.bounds.height ?? 0) / 1080) : 1 }
    private func tellScreenZoom() {
        let there = screenZoom > 1 ? "'width=\(Int((web.superview?.bounds.width ?? 0) / screenZoom)), viewport-fit=cover'" : "null"
        web.evaluateJavaScript("(m => { if (m) { m.dataset.device ??= m.content; m.content = \(there) ?? m.dataset.device } })(document.querySelector('meta[name=viewport]'))")
        webviews.values.forEach { place($0, $0.rect) }
    }
    // In the page under the pointer: Heroic's own, or a store's over it.
    private func script(_ source: String, at p: CGPoint, by d: CGPoint = .zero, typing c: String = "") {
        let child = webviews.values.first { !$0.web.isHidden && $0.web.frame.contains(p) }?.web
        let page: WKWebView = child ?? web, o = child?.frame.origin ?? .zero, z = child == nil ? web.pageZoom * screenZoom : 1
        page.callAsyncJavaScript(source, arguments: ["x": (p.x - o.x) / z, "y": (p.y - o.y) / z, "dx": d.x / z, "dy": d.y / z, "c": c], in: nil, in: .page)
    }

    // Node is prepared (signed on the device, the first time a while) and Heroic started off the main thread. A Cancel
    // before Node starts leaves it unstarted; after, Node stays (it cannot unload), so only a restart tries again.
    private var startedNode = false
    private func start() {
        let kit = kit, node = nodeBinary, heroic = heroic
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var error: NSError?
            var message: String?
            if ShackNodePrepare(node.path, &error) == nil {
                message = "Node is not ready: \(error?.localizedDescription ?? "no node at \(node.path)")"
            } else {
                let go = DispatchQueue.main.sync { () -> Bool in
                    guard let self, !self.finished else { return false }
                    self.startedNode = true
                    return true
                }
                guard go else { return }
                do { try heroic.start(withKit: kit.path) } catch { message = error.localizedDescription }
            }
            DispatchQueue.main.async {
                if let message { self?.finish(message); return }
                // Node runs: its page.load must come, or the start failed (the Cancel button stays too).
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageWait) { [weak self] in
                    guard let self, !self.pageLoaded else { return }
                    self.finish(Self.notStarted)
                }
            }
        }
    }

    // After the current SwiftUI update: close changes the launcher's page.
    private func fail(_ message: String) { DispatchQueue.main.async { self.finish(message) } }

    // Back to MacShack's start screen: Heroic quit, ended or did not start.
    private func finish(_ message: String?) {
        guard !finished else { return }
        finished = true
        pads.stop()
        PlayDisplayStop()
        heroic.toPage = nil
        heroic.hostCall = nil
        heroic.onEnded = nil
        heroic.onPageLoad = nil
        webviews.values.forEach { $0.close() }
        webviews = [:]
        // A dialog still up is answered as dismissed, so Heroic's call on Node settles, and goes with the view.
        let open = openDialogs.values
        openDialogs = [:]
        for dialog in open {
            dialog.answerDefault()
            dialog.controller.presentingViewController?.dismiss(animated: false)
        }
        web?.stopLoading()
        close(message)
    }

    // MARK: Messages

    private func deliver(_ message: [AnyHashable: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.__macshackDeliver && window.__macshackDeliver(\(json))")
    }

    private func deliverWebviewEvent(view: Int, event: String, detail: [String: Any]) {
        deliver(["t": "webview-event", "view": view, "event": event, "detail": detail])
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only Heroic's own page talks to Node: not a store page, and not a page the main view was led to.
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "heroic-app",
              let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
        switch t {
        case "ipc-invoke", "ipc-send": heroic.fromPage(body)
        case "webview": webviewMessage(body)
        default: break
        }
    }

    // MARK: <webview>

    private func webviewMessage(_ body: [String: Any]) {
        guard let id = body["view"] as? Int, let op = body["op"] as? String else { return }
        let args = body["args"] as? [Any] ?? []
        if op == "create" { return create(id, args.first as? [String: Any] ?? [:]) }
        guard let child = webviews[id] else { return }
        switch op {
        case "rect": place(child, args.first as? [String: Any] ?? [:])
        case "loadURL": child.load(args.first as? String ?? "")
        case "reload": child.web.reload()
        case "stop": child.web.stopLoading()
        case "goBack": child.web.goBack()
        case "goForward": child.web.goForward()
        case "setUserAgent": child.web.customUserAgent = (args.first as? String).flatMap { $0.isEmpty ? nil : $0 }
        case "focus": child.web.becomeFirstResponder()
        case "executeJavaScript":
            guard args.count == 2, let script = args[0] as? Int, let code = args[1] as? String else { return }
            // Electron waits for a promise the code returns; callAsyncJavaScript does too.
            child.web.callAsyncJavaScript("return await eval(code)", arguments: ["code": code], in: nil, in: .page) { [weak self] result in
                var detail: [String: Any] = ["id": script]
                switch result {
                case .success(let value):
                    detail["ok"] = true
                    detail["value"] = JSONSerialization.isValidJSONObject([value]) ? value : String(describing: value)
                case .failure(let error):
                    detail["ok"] = false
                    detail["error"] = error.localizedDescription
                }
                self?.deliverWebviewEvent(view: id, event: "js-result", detail: detail)
            }
        case "destroy":
            child.close()
            webviews[id] = nil
        default: break
        }
    }

    private func create(_ id: Int, _ options: [String: Any]) {
        webviews[id]?.close()
        let child = HeroicWebview(store: store(for: options["partition"] as? String ?? "")) { [weak self] event, detail in
            self?.deliverWebviewEvent(view: id, event: event, detail: detail)
        }
        webviews[id] = child
        // Over the page, at the element's place: WKWebView draws its page in its scroll view, below its own subviews.
        child.web.isHidden = true
        web.addSubview(child.web)
        place(child, options["rect"] as? [String: Any] ?? [:])
        if let agent = options["useragent"] as? String, !agent.isEmpty { child.web.customUserAgent = agent }
        child.load(options["src"] as? String ?? "")
    }

    // The element's rect is in CSS pixels of the page's viewport, and one CSS pixel is pageZoom points (Heroic's Zoom
    // setting, page.zoom). The rect is kept so a new zoom can place the view again: the page sends a rect only when the
    // CSS-pixel one changes. The view's own page stays at 1: a page with width=device-width (Amazon's) is laid out at
    // the view's width in points whatever the pageZoom, so at Heroic's 80% it filled only 80% of the view.
    private func place(_ child: HeroicWebview, _ rect: [String: Any]) {
        child.rect = rect
        func value(_ key: String) -> CGFloat { CGFloat((rect[key] as? NSNumber)?.doubleValue ?? 0) * web.pageZoom * screenZoom }
        child.web.frame = CGRect(x: value("x"), y: value("y"), width: value("width"), height: value("height"))
        // Still loading while hidden: Heroic hides the element until its dom-ready.
        child.web.isHidden = !((rect["visible"] as? Bool) ?? false) || child.web.frame.isEmpty
    }

    // One website data store per partition, as Electron keeps one session per partition: persist: ones on disk, others
    // in memory. A persist: store's identifier comes from the partition's name alone, so the same name always finds the
    // same store (Heroic's sign-ins stay) with nothing kept elsewhere that could be lost.
    private func store(for partition: String) -> WKWebsiteDataStore {
        if partition.isEmpty { return .default() }
        if let known = stores[partition] { return known }
        let store: WKWebsiteDataStore
        if partition.hasPrefix("persist:") {
            store = WKWebsiteDataStore(forIdentifier: Self.storeID(partition))
        } else {
            store = .nonPersistent()
        }
        stores[partition] = store
        return store
    }

    // A name-based UUID: the first 16 bytes of SHA-256 over MacShack's prefix and the partition's name, with the UUID
    // version (8, a custom hash) and variant bits set.
    static func storeID(_ partition: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("MacShack Heroic partition \(partition)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    // MARK: Heroic's page itself

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        // A new page has no <webview> elements yet.
        webviews.values.forEach { $0.close() }
        webviews = [:]
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tellPageZoom()
        pads.again()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tellPageZoom()
        tellScreenZoom()
        spinner.stopAnimating()
        spinner.superview?.isHidden = true
    }

    // The page's CSS learns the page zoom as --macshack-page-zoom: the safe-area insets (env(safe-area-inset-*)) are in
    // points, and the kit's build of Heroic divides them by the zoom, so its controls keep clear of an iPhone's corners
    // and notch at any Zoom setting. Told when the zoom changes and on each load (a new page starts without it).
    private func tellPageZoom() {
        web?.evaluateJavaScript("document.documentElement.style.setProperty('--macshack-page-zoom', '\(Double(web.pageZoom))')")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if !finished { webView.load(URLRequest(url: Self.page)) }
    }

    // The main view stays on Heroic's page: a web link Heroic follows in its own window opens in the browser, as Heroic
    // opens links in Electron.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if url.scheme == "heroic-app" || url.scheme == "about" || action.targetFrame?.isMainFrame == false { return decisionHandler(.allow) }
        if url.scheme == "http" || url.scheme == "https" { UIApplication.shared.open(url) }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, url.scheme == "http" || url.scheme == "https" { UIApplication.shared.open(url) }
        return nil
    }

    // MARK: Host calls

    // Heroic's host calls that need MacShack's screen, on ShackHeroic's background queue, which waits for
    // the answer. nil leaves a call to ShackHeroic's defaults, which also open shell.openExternal's link with
    // UIApplication.open.
    private func hostCall(_ method: String, _ params: [AnyHashable: Any]) -> Any? {
        switch method {
        case "dialog.open":
            let properties = params["properties"] as? [String] ?? []
            let picked = onMain { done in self.pick(folders: properties.contains("openDirectory"), many: properties.contains("multiSelections"), done: done) }
            return ["canceled": picked.isEmpty, "filePaths": picked]
        case "dialog.message":
            let given = (params["buttons"] as? [String] ?? []).filter { !$0.isEmpty }
            let title = params["title"] as? String, text = params["message"] as? String
            let response = onMain { done in self.ask(title: title, message: text, buttons: given.isEmpty ? ["OK"] : given, done: done) }
            return ["response": response]
        case "notify":
            let title = params["title"] as? String ?? "Heroic", body = params["body"] as? String ?? ""
            // Only if MacShack may already notify: Heroic's notices are not worth a permission prompt.
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
            return NSNull()
        case "page.zoom":
            // Heroic's Zoom setting, as Electron's zoom factor. pageZoom lays the page out again at that size, as
            // Electron's zoom does, where a scroll view's zoom would only magnify it. Heroic's slider comes to about
            // 0.6-2.5 here; the clamp only keeps a bad value from making the page unusable. The <webview> views are
            // placed again at the new scale.
            guard let factor = (params["factor"] as? NSNumber)?.doubleValue, factor.isFinite, factor > 0 else { return NSNull() }
            DispatchQueue.main.async {
                guard self.web != nil else { return }
                self.web.pageZoom = CGFloat(min(max(factor, 0.25), 5))
                self.tellPageZoom()
                self.webviews.values.forEach { self.place($0, $0.rect) }
            }
            return NSNull()
        case "session.clear":
            // Heroic's sign-out empties its store's partition, so the sign-in page asks for the account again.
            // No partition would be the app's default store, which MacShack's other web pages share: left alone.
            let partition = params["partition"] as? String ?? ""
            if partition.isEmpty { return [String: Any]() }
            return onMain { done in
                self.store(for: partition).removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                    done([String: Any]())
                }
            }
        default:
            return nil
        }
    }

    // Runs work on the main queue and waits for the answer it gives.
    private func onMain<T>(_ work: @escaping (@escaping (T) -> Void) -> Void) -> T {
        let done = DispatchSemaphore(value: 0)
        var answer: T?
        DispatchQueue.main.async { work { value in answer = value; done.signal() } }
        done.wait()
        return answer!
    }

    // The host calls' dialogs still waiting for an answer, each with its "dismissed" answer.
    private struct OpenDialog {
        let controller: UIViewController
        let answerDefault: () -> Void
    }
    private var openDialogs: [UUID: OpenDialog] = [:]

    // Shows a host call's dialog (on the main queue). done is called exactly once: with the dialog's answer, or with
    // fallback when the dialog cannot be shown or Heroic's view goes first, so the waiting call never hangs.
    private func dialog<T>(fallback: T, done: @escaping (T) -> Void, make: (@escaping (T) -> Void) -> UIViewController) {
        let id = UUID()
        var answered = false
        let answer: (T) -> Void = { [weak self] value in
            guard !answered else { return }
            answered = true
            self?.openDialogs[id] = nil
            done(value)
        }
        guard !finished else { return answer(fallback) }
        let controller = make(answer)
        openDialogs[id] = OpenDialog(controller: controller, answerDefault: { answer(fallback) })
        show(controller, tries: 30) { answer(fallback) }
    }

    // Presents over the topmost screen. While one is still leaving (Heroic's previous message box, just answered),
    // UIKit would refuse a new one: it waits for it, a tenth of a second at a time. A refused presentation counts as
    // dismissed.
    private func show(_ controller: UIViewController, tries: Int, failed: @escaping () -> Void) {
        guard !finished, var top = view.window?.rootViewController else { return failed() }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        if top.presentedViewController != nil {
            guard tries > 0 else { return failed() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self else { return failed() }
                self.show(controller, tries: tries - 1, failed: failed)
            }
            return
        }
        top.present(controller, animated: true)
        if controller.presentingViewController == nil { failed() }
    }

    private func pick(folders: Bool, many: Bool, done: @escaping ([String]) -> Void) {
        dialog(fallback: [String](), done: done) { answer in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: folders ? [.folder] : [.item], asCopy: false)
            picker.allowsMultipleSelection = many
            let delegate = DocumentPick { urls in
                // Node reads the place directly, for as long as MacShack runs: the access is never given back.
                answer(urls.map { url in _ = url.startAccessingSecurityScopedResource(); return url.path })
            }
            picker.delegate = delegate
            // The picker keeps only a weak delegate: it lives as long as the picker.
            objc_setAssociatedObject(picker, &DocumentPick.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return picker
        }
    }

    private func ask(title: String?, message: String?, buttons: [String], done: @escaping (Int) -> Void) {
        dialog(fallback: 0, done: done) { answer in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            for (index, name) in buttons.enumerated() { alert.addAction(UIAlertAction(title: name, style: .default) { _ in answer(index) }) }
            return alert
        }
    }
}

// The document picker's answer, once: the picked places, or none when cancelled.
private final class DocumentPick: NSObject, UIDocumentPickerDelegate {
    nonisolated(unsafe) static var key = 0
    private var done: (([URL]) -> Void)?
    init(_ done: @escaping ([URL]) -> Void) { self.done = done }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done?(urls); done = nil }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done?([]); done = nil }
}

// WKUserContentController keeps its handlers: through this, it does not keep Heroic's controller.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// MARK: - A <webview>: a native web view and Electron's events for it

final class HeroicWebview: NSObject, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    // The element's rect as the page last sent it, in CSS pixels.
    var rect: [String: Any] = [:]
    private let emit: (String, [String: Any]) -> Void
    private var provisional = false
    private var reportedURL: String?
    private var caught: String?
    private var observations: [NSKeyValueObservation] = []

    init(store: WKWebsiteDataStore, emit: @escaping (String, [String: Any]) -> Void) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: config)
        self.emit = emit
        super.init()
        #if DEBUG
        web.isInspectable = true
        #endif
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = self
        web.uiDelegate = self
        observations = [
            web.observe(\.title, options: [.new]) { [weak self] web, _ in
                if let title = web.title, !title.isEmpty { self?.send("page-title-updated", ["title": title, "explicitSet": true]) }
            },
            // A page's own history changes (pushState, a #fragment) move the URL without a navigation. The URL also
            // shows a load's request for a moment, before the load starts or is cancelled: a change counts once it
            // has lasted with no load under way.
            web.observe(\.url, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.urlSettled() }
            }
        ]
    }

    private func urlSettled() {
        guard !provisional, !web.isLoading, let url = web.url?.absoluteString, url != reportedURL else { return }
        reportedURL = url
        send("did-navigate-in-page", ["url": url, "isMainFrame": true])
    }

    func load(_ src: String) {
        guard !src.isEmpty, let url = URL(string: src) else { return }
        web.load(URLRequest(url: url))
    }

    func close() {
        observations = []
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.removeFromSuperview()
    }

    private func send(_ event: String, _ detail: [String: Any] = [:]) {
        var detail = detail
        detail["canGoBack"] = web.canGoBack
        detail["canGoForward"] = web.canGoForward
        emit(event, detail)
    }

    private static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".localhost")
    }

    // A sign-in that ends at localhost (Epic's code, as Electron's Heroic reads it: nothing listens there): Heroic sees
    // the navigation and its dom-ready with that URL, as it would see Electron's error page load, and the view stays
    // where it was, since nothing on iOS would answer.
    private func caughtRedirect(_ url: String) {
        guard caught != url else { return }
        caught = url
        send("will-navigate", ["url": url])
        send("did-start-navigation", ["url": url, "isMainFrame": true, "isInPlace": false])
        send("did-navigate", ["url": url, "httpResponseCode": 200])
        send("dom-ready")
        send("did-stop-loading")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // A pop-up has no frame yet (createWebViewWith below); a frame inside the page is the page's own business.
        guard action.targetFrame?.isMainFrame == true, let url = action.request.url else { return decisionHandler(.allow) }
        let text = url.absoluteString
        switch url.scheme?.lowercased() {
        case "http", "https":
            if Self.isLocal(url) { caughtRedirect(text); return decisionHandler(.cancel) }
            send("will-navigate", ["url": text])
            send("did-start-navigation", ["url": text, "isMainFrame": true, "isInPlace": false])
            decisionHandler(.allow)
        case "about", "data", "blob", "javascript":
            decisionHandler(.allow)
        default:
            // itch.io's itch://oauth-callback and the like: Heroic reads them from will-navigate or the failed load.
            send("will-navigate", ["url": text])
            send("did-start-navigation", ["url": text, "isMainFrame": true, "isInPlace": false])
            send("did-fail-load", ["errorCode": -3, "errorDescription": "ERR_ABORTED", "validatedURL": text, "isMainFrame": true])
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        provisional = true
        send("did-start-loading")
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        if let url = webView.url?.absoluteString { send("did-redirect-navigation", ["url": url, "isMainFrame": true]) }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        provisional = false
        let url = webView.url?.absoluteString ?? ""
        reportedURL = url
        send("did-navigate", ["url": url, "httpResponseCode": 200])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        send("dom-ready")
        send("did-finish-load")
        send("did-stop-loading")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        provisional = false
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        let failing = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        let url = failing?.absoluteString ?? ""
        // A redirect to localhost that got past the policy check fails to connect: the same sign-in code.
        if let failing, Self.isLocal(failing) { return caughtRedirect(url) }
        if error.code == NSURLErrorCancelled && error.domain == NSURLErrorDomain { return send("did-stop-loading") }
        send("did-fail-load", ["errorCode": error.code, "errorDescription": error.localizedDescription, "validatedURL": url, "isMainFrame": true])
        send("did-stop-loading")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // Heroic's store views allow pop-ups, which Electron opens as new windows; here the element loads them in the same
    // view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url?.absoluteString, !url.isEmpty { send("new-window", ["url": url]) }
        return nil
    }
}

// MARK: - heroic-app: the kit's files, and Heroic's electron-store files

// The kit's root (Heroic's page, assets, locales, icons) at heroic-app://app/, and Heroic's electron-store files at
// heroic-app://app/__macshack/store/<path>.json, GET and PUT, from the folder the backend keeps them in. Store requests
// are answered in order on one queue: the page reads them back synchronously right after writing.
final class HeroicKitFiles: NSObject, WKURLSchemeHandler {
    private let root: URL
    private let stores: URL
    private let files = DispatchQueue(label: "heroic-app-files", qos: .userInitiated, attributes: .concurrent)
    private let storeQueue = DispatchQueue(label: "heroic-app-stores", qos: .userInitiated)
    private var stopped = Set<ObjectIdentifier>()
    private static let storePrefix = "/__macshack/store/"

    init(root: URL, stores: URL) {
        self.root = root.standardizedFileURL
        self.stores = stores.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        stopped.remove(ObjectIdentifier(task))
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        let path = url.path
        if path.hasPrefix(Self.storePrefix) {
            let request = task.request
            storeQueue.async { self.store(String(path.dropFirst(Self.storePrefix.count)), request: request, task: task) }
            return
        }
        files.async {
            let file = self.root.appendingPathComponent(path).standardizedFileURL
            guard file.path.hasPrefix(self.root.path + "/"), let data = try? Data(contentsOf: file) else {
                return self.reply(task, url: url, status: 404, type: "text/plain", body: Data())
            }
            self.reply(task, url: url, status: 200, type: Self.type(of: file), body: data)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }

    private func store(_ relative: String, request: URLRequest, task: WKURLSchemeTask) {
        let url = request.url!
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard relative.hasSuffix(".json"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return reply(task, url: url, status: 400, type: "text/plain", body: Data())
        }
        let file = stores.appendingPathComponent(relative)
        let fm = FileManager.default
        switch request.httpMethod ?? "GET" {
        case "GET":
            if let data = fm.contents(atPath: file.path) { reply(task, url: url, status: 200, type: "application/json", body: data) }
            else { reply(task, url: url, status: 404, type: "application/json", body: Data()) }
        case "PUT":
            var body = request.httpBody ?? Data()
            if request.httpBody == nil, let stream = request.httpBodyStream { body = Self.read(stream) }
            do {
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try body.write(to: file, options: .atomic)
                reply(task, url: url, status: 200, type: "text/plain", body: Data())
            } catch {
                NSLog("[MacShack] Heroic: could not write %@: %@", file.path, error.localizedDescription)
                reply(task, url: url, status: 500, type: "text/plain", body: Data())
            }
        default:
            reply(task, url: url, status: 405, type: "text/plain", body: Data())
        }
    }

    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        stream.open()
        defer { stream.close() }
        while true {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private static func type(of file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        default: return UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    // WebKit's task calls belong on the main thread, and never after the task was stopped.
    private func reply(_ task: WKURLSchemeTask, url: URL, status: Int, type: String, body: Data) {
        DispatchQueue.main.async {
            guard !self.stopped.contains(ObjectIdentifier(task)) else { return }
            let headers = ["Content-Type": type, "Content-Length": String(body.count), "Cache-Control": "no-cache"]
            task.didReceive(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
            task.didReceive(body)
            task.didFinish()
        }
    }
}

// heroic: and imagecache: (Heroic's game art cache), answered by Heroic's own protocol handlers on Node.
final class HeroicProtocolForward: NSObject, WKURLSchemeHandler {
    private let heroic: ShackHeroic
    private var stopped = Set<ObjectIdentifier>()

    init(heroic: ShackHeroic) { self.heroic = heroic }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        stopped.remove(ObjectIdentifier(task))
        heroic.protocolRequest(task.request) { response, body in
            // The page's origin is heroic-app:, so a script's fetch here needs CORS.
            var headers = response.allHeaderFields as? [String: String] ?? [:]
            if headers.keys.first(where: { $0.lowercased() == "access-control-allow-origin" }) == nil { headers["Access-Control-Allow-Origin"] = "*" }
            let answer = HTTPURLResponse(url: response.url ?? task.request.url!, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!
            DispatchQueue.main.async {
                guard !self.stopped.contains(ObjectIdentifier(task)) else { return }
                task.didReceive(answer)
                task.didReceive(body)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }
}
