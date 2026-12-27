// Simulator check of Heroic's screens (host/HeroicView.swift) against a built Heroic kit, with a stand-in ShackHeroic
// instead of Node (MacShack has no simulator build; Node runs only on the device). It shows Heroic's page from the kit
// with the kit's bridge and preload injected, answers the page's invokes as Node does when no handler is registered,
// and then checks from the page: window.api, MacShack Play's facts (window.macshackPlayFacts, from a stand-in
// ShackSteamWebFacts), an invoke's round trip, an ipc-event, the electron-store requests (a value written and read back,
// and its file), and a <webview> (a page loaded in a native view, Epic's localhost sign-in redirect, itch.io's itch://
// callback), session.clear (a cookie in persist:epic is gone after it), page.zoom (the page laid out again at the factor), what a TV or monitor's controls click and type (HeroicTrackpad's scripts), and the host-call dialogs (one waiting for the one before it to leave, both answered when Heroic quits).
// The results go to Documents/heroic-view.txt in the app's container, ending "heroic view ok" when everything held.
// Booted simulator, after heroic-kit/build.sh (which leaves the kit in build/heroic-kit/kit):
// S=$(xcrun --sdk iphonesimulator --show-sdk-path); A=/tmp/HeroicPreview.app; rm -rf $A; mkdir -p $A
// for f in play/PlayDisplay host/ShackTouchPad; do clang -fobjc-arc -target arm64-apple-ios26.0-simulator -isysroot $S -c $f.m -o /tmp/$(basename $f).o; done
// swiftc -parse-as-library -target arm64-apple-ios26.0-simulator -sdk $S -import-objc-header host/probe/test_screen_controls.h \
//   host/HeroicView.swift host/HeroicScreen.swift play/ScreenControls.swift play/ScreenPointer.swift play/ControlsEditor.swift host/TouchControls.swift \
//   host/probe/test_heroic_view.swift /tmp/PlayDisplay.o /tmp/ShackTouchPad.o -o $A/HeroicPreview && cp host/probe/test_heroic_view.plist $A/Info.plist
// cp -R build/heroic-kit/kit $A/HeroicKit && codesign -fs - $A
// xcrun simctl install booted $A && xcrun simctl launch booted com.example.heroic-preview
// sleep 30; cat "$(xcrun simctl get_app_container booted com.example.heroic-preview data)/Documents/heroic-view.txt"
import SwiftUI
import WebKit

@main
struct HeroicPreview: App {
    @State private var closed: String?

    var body: some Scene {
        WindowGroup {
            if let closed {
                Text("closed: \(closed)")
            } else {
                HeroicView(kit: Bundle.main.bundleURL.appendingPathComponent("HeroicKit"), node: URL(fileURLWithPath: "/stub"),
                           close: { closed = $0 ?? "quit" })
                    .ignoresSafeArea()
                    .onAppear { Check.shared.begin() }
            }
        }
    }
}

enum WindowsSetup { static let group: URL? = nil }

// ShackHeroic's interface as HeroicView uses it, without Node.
final class ShackHeroic: NSObject {
    private static let one = ShackHeroic()
    static func shared() -> ShackHeroic { one }
    let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Home").path
    var toPage: (([AnyHashable: Any]) -> Void)?
    var onEnded: ((Int32) -> Void)?
    var onPageLoad: (() -> Void)?
    var hostCall: ((String, [AnyHashable: Any]) -> Any?)?
    var invoked: [String] = []

    func start(withKit kit: String) throws {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.onPageLoad?() }   // Node's page.load
    }

    func fromPage(_ message: [AnyHashable: Any]) {
        guard let channel = message["channel"] as? String else { return }
        DispatchQueue.main.async {
            self.invoked.append(channel)
            guard message["t"] as? String == "ipc-invoke", let id = message["id"] else { return }
            if channel == "macshackCheck" {
                self.toPage?(["t": "ipc-result", "id": id, "ok": true, "value": ["echo": message["args"] ?? NSNull()]])
            } else {
                self.toPage?(["t": "ipc-result", "id": id, "ok": false, "error": "No handler registered for '\(channel)'"])
            }
        }
    }

    func protocolRequest(_ request: URLRequest, reply: @escaping (HTTPURLResponse, Data) -> Void) {
        reply(HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: "HTTP/1.1", headerFields: [:])!, Data())
    }
}

func ShackNodePrepare(_ nodeBinary: String, _ error: NSErrorPointer) -> String? { nodeBinary }

// HeroicKit's message for a Cancel while Heroic starts (host/HeroicKit.swift, which needs the rest of the app).
enum HeroicKit { static let cancelled = "cancelled" }

// ShackSteamWebFacts (host/ShackSteamWeb.m) as HeroicView calls it, with fixed facts: the page must have exactly these.
let standInFacts = #"{"sizes":[{"data":"944x656","label":"944 x 656 (this screen, lighter)"}],"hz":120}"#
func ShackSteamWebFacts(_ screenPoints: CGSize, _ scale: CGFloat, _ hz: Int) -> String { standInFacts }

// The checks, run in Heroic's page once it has loaded.
@MainActor
final class Check {
    static let shared = Check()
    private var lines: [String] = []
    private var failed = false
    private let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("heroic-view.txt")

    private func note(_ line: String, ok: Bool = true) {
        if !ok { failed = true }
        lines.append((ok ? "ok   " : "FAIL ") + line)
        try? lines.joined(separator: "\n").appending("\n").write(to: out, atomically: true, encoding: .utf8)
    }

    private func page() -> WKWebView? {
        func find(_ view: UIView) -> WKWebView? {
            if let web = view as? WKWebView, web.url?.scheme == "heroic-app" { return web }
            for sub in view.subviews { if let web = find(sub) { return web } }
            return nil
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { if let web = find(window) { return web } }
        }
        return nil
    }

    private func js(_ web: WKWebView, _ code: String) async -> Any? {
        do { return try await web.callAsyncJavaScript(code, contentWorld: .page) } catch { return "error: \(error)" }
    }

    func begin() {
        try? FileManager.default.removeItem(at: out)
        Task { await run() }
    }

    private func run() async {
        var web: WKWebView?
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            if let found = page(), found.isLoading == false { web = found; break }
        }
        guard let web else { return note("Heroic's page did not load", ok: false) }
        try? await Task.sleep(for: .seconds(3))   // Heroic's first render and its first invokes
        let title = await js(web, "return document.title")
        note("page loaded: \(web.url?.absoluteString ?? "") title \(title ?? "")")
        let root = await js(web, "return document.getElementById('root')?.children.length ?? -1") as? Int ?? -1
        note("React rendered into #root (\(root) children)", ok: root > 0)
        let api = await js(web, "return typeof window.api === 'object' ? Object.keys(window.api).length : 0") as? Int ?? 0
        note("window.api has \(api) functions", ok: api > 100)
        note("the page's invokes reached the host: \(Set(ShackHeroic.shared().invoked).count) channels, e.g. \(ShackHeroic.shared().invoked.prefix(5))",
             ok: !ShackHeroic.shared().invoked.isEmpty)
        let facts = await js(web, "return JSON.stringify(window.macshackPlayFacts ?? null)") as? String
        let factsOK = await js(web, """
            const f = window.macshackPlayFacts
            return JSON.stringify(f) === JSON.stringify(\(standInFacts)) && f.hz > 0 && /^[0-9]+x[0-9]+$/.test(f.sizes[0].data)
            """) as? Bool
        note("MacShack Play's facts reach the page: \(facts ?? "nil")", ok: factsOK == true)
        let echo = await js(web, "const r = await window.__macshackIpc.invoke('macshackCheck', 1, 'two'); return JSON.stringify(r)") as? String
        note("invoke round trip: \(echo ?? "nil")", ok: echo == "{\"echo\":[1,\"two\"]}")
        _ = await js(web, "window.macshackHeard = []; window.__macshackIpc.on('macshackEvent', (...a) => window.macshackHeard.push(a)); return 0")
        ShackHeroic.shared().toPage?(["t": "ipc-event", "channel": "macshackEvent", "args": ["hello", 2]])
        try? await Task.sleep(for: .milliseconds(200))
        let heard = await js(web, "return JSON.stringify(window.macshackHeard)") as? String
        note("ipc-event delivered: \(heard ?? "nil")", ok: heard == "[[\"hello\",2]]")

        let stored = await js(web, """
            window.api.storeNew('macshackCheck', { cwd: 'store', name: 'macshack-check' })
            window.api.storeSet('macshackCheck', 'a.b', 42)
            return JSON.stringify([window.api.storeGet('macshackCheck', 'a.b'), window.api.storeHas('macshackCheck', 'a'), window.api.storeGet('macshackCheck', 'missing', 'fallback')])
            """) as? String
        note("electron-store through the host: \(stored ?? "nil")", ok: stored == "[42,true,\"fallback\"]")
        let file = URL(fileURLWithPath: ShackHeroic.shared().home).appendingPathComponent("Library/Application Support/heroic/store/macshack-check.json")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        note("its file: \(text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: ""))", ok: text.contains("42"))

        _ = await js(web, """
            window.macshackEvents = []
            const v = document.createElement('webview')
            for (const e of ['did-start-loading', 'did-navigate', 'dom-ready', 'will-navigate', 'did-fail-load', 'did-stop-loading'])
              v.addEventListener(e, (ev) => window.macshackEvents.push(e + ' ' + (ev.url || ev.validatedURL || '')))
            v.setAttribute('partition', 'persist:macshack-check')
            v.setAttribute('src', 'https://example.com/')
            v.style.cssText = 'position:fixed;left:40px;top:40px;width:400px;height:220px;z-index:2147483647;display:block'
            document.body.append(v)
            window.macshackView = v
            return 0
            """)
        var events = ""
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            events = await js(web, "return window.macshackEvents.join(' | ')") as? String ?? ""
            if events.contains("dom-ready") { break }
        }
        let url = await js(web, "return window.macshackView.getURL()") as? String
        note("webview loaded example.com: \(events)", ok: events.contains("dom-ready") && url == "https://example.com/")
        let shown = web.subviews.compactMap { $0 as? WKWebView }.filter { !$0.isHidden }
        note("a native view at the element's place: \(shown.map { NSCoder.string(for: $0.frame) })", ok: shown.contains { $0.frame == CGRect(x: 40, y: 40, width: 400, height: 220) })
        // At a page zoom of 0.8 (Heroic's Zoom setting, page.zoom) one CSS pixel is 0.8 points: the native view moves
        // and shrinks with the element, and comes back at 1.
        let zoomHost = ShackHeroic.shared().hostCall!
        func zoom(_ factor: Double) async {
            _ = await withCheckedContinuation { done in
                DispatchQueue.global().async { done.resume(returning: zoomHost("page.zoom", ["factor": factor])) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        func shownFrames() -> [CGRect] { web.subviews.compactMap { $0 as? WKWebView }.filter { !$0.isHidden }.map(\.frame) }
        await zoom(0.8)
        let at80 = shownFrames()
        note("at page zoom 0.8 the native view is placed at 0.8 points per CSS pixel: \(at80.map { NSCoder.string(for: $0) })",
             ok: at80.contains { abs($0.minX - 32) < 0.5 && abs($0.minY - 32) < 0.5 && abs($0.width - 320) < 0.5 && abs($0.height - 176) < 0.5 })
        await zoom(1)
        note("and back at 1: \(shownFrames().map { NSCoder.string(for: $0) })", ok: shownFrames().contains(CGRect(x: 40, y: 40, width: 400, height: 220)))

        let epic = "http://localhost/launcher/authorized?code=macshack"
        _ = await js(web, "window.macshackEvents = []; window.macshackView.loadURL('\(epic)'); return 0")
        try? await Task.sleep(for: .seconds(2))
        events = await js(web, "return window.macshackEvents.join(' | ')") as? String ?? ""
        let epicURL = await js(web, "return window.macshackView.getURL()") as? String
        note("Epic's localhost redirect seen: \(events); getURL \(epicURL ?? "nil")", ok: epicURL == epic && events.contains("dom-ready"))

        _ = await js(web, "window.macshackEvents = []; window.macshackView.loadURL('itch://oauth-callback?code=x&state=y'); return 0")
        try? await Task.sleep(for: .seconds(1))
        events = await js(web, "return window.macshackEvents.join(' | ')") as? String ?? ""
        note("itch.io's callback seen: \(events)", ok: events.contains("will-navigate itch://oauth-callback"))

        _ = await js(web, "window.macshackView.remove(); return 0")
        try? await Task.sleep(for: .milliseconds(500))
        let left = web.subviews.compactMap { $0 as? WKWebView }.count
        note("the native view goes with the element (\(left) left)", ok: left == 0)

        // session.clear, as Heroic's Epic sign-out asks it: a cookie set in persist:epic's data store is gone after it.
        let epicStore = WKWebsiteDataStore(forIdentifier: HeroicController.storeID("persist:epic"))
        let cookie = HTTPCookie(properties: [.domain: "example.com", .path: "/", .name: "macshack-check", .value: "fake",
                                             .expires: Date(timeIntervalSinceNow: 3600)])!
        await epicStore.httpCookieStore.setCookie(cookie)
        let before = await epicStore.httpCookieStore.allCookies().filter { $0.name == "macshack-check" }.count
        let clearHost = ShackHeroic.shared().hostCall!
        let cleared = await withCheckedContinuation { done in
            DispatchQueue.global().async { done.resume(returning: clearHost("session.clear", ["partition": "persist:epic"])) }
        }
        let after = await epicStore.httpCookieStore.allCookies().filter { $0.name == "macshack-check" }.count
        note("session.clear empties persist:epic: cookies \(before) then \(after), answer \(cleared.map { "\($0)" } ?? "nil")",
             ok: before == 1 && after == 0 && (cleared as? [String: Any])?.isEmpty == true)

        // page.zoom, Heroic's Zoom setting as Electron's factor: the web view's page zoom, and the page laid out again
        // wider at 0.8 rather than magnified (its viewport grows by 1 / 0.8), then back at 1.
        let wideBefore = await js(web, "return window.innerWidth") as? Int ?? 0
        _ = await withCheckedContinuation { done in
            DispatchQueue.global().async { done.resume(returning: clearHost("page.zoom", ["factor": 0.8])) }
        }
        try? await Task.sleep(for: .seconds(1))
        let wideAt80 = await js(web, "return window.innerWidth") as? Int ?? 0
        note("page.zoom 0.8: pageZoom \(web.pageZoom), viewport \(wideBefore) then \(wideAt80) wide",
             ok: abs(web.pageZoom - 0.8) < 0.001 && abs(Double(wideAt80) - Double(wideBefore) / 0.8) <= 2)
        // Heroic sets its zoom at start before its page has loaded: the zoom is the web view's and lasts across loads.
        web.reload()
        try? await Task.sleep(for: .seconds(3))
        let wideReloaded = await js(web, "return window.innerWidth") as? Int ?? 0
        note("page.zoom lasts across a page load: viewport \(wideReloaded) wide after a reload", ok: wideReloaded == wideAt80)
        // The page's CSS has the zoom (--macshack-page-zoom), so Console Mode's safe-area padding, divided by it, comes to
        // the screen's inset in points: clear of an iPhone's rounded corners and notch at any Zoom setting.
        let told = await js(web, "return getComputedStyle(document.documentElement).getPropertyValue('--macshack-page-zoom').trim()") as? String ?? ""
        let padding = await js(web, "return parseFloat(getComputedStyle(document.querySelector('.ConsoleMode')).paddingLeft)") as? Double ?? -1
        let inset = Double(web.safeAreaInsets.left)
        note("the page is told its zoom (\(told)), and Console Mode's left padding \(padding) CSS px is \(padding * Double(web.pageZoom)) pt for a \(inset) pt inset",
             ok: told == "0.8" && abs(padding * Double(web.pageZoom) - inset) < 1)
        _ = await withCheckedContinuation { done in
            DispatchQueue.global().async { done.resume(returning: clearHost("page.zoom", ["factor": 1])) }
        }
        try? await Task.sleep(for: .seconds(1))
        note("page.zoom 1: pageZoom \(web.pageZoom)", ok: web.pageZoom == 1)

        // Host-call dialogs: a message box shown while the one before it is still leaving waits for it, and Heroic's
        // view going (app.quit) answers every open dialog as dismissed, so no call is left waiting.
        let hostCall = ShackHeroic.shared().hostCall!
        var answers: [String] = []
        func call(_ title: String) {
            DispatchQueue.global().async {
                let answer = hostCall("dialog.message", ["title": title, "message": "check", "buttons": ["Yes", "No"]])
                DispatchQueue.main.async { answers.append("\(title) \(answer.map { "\($0)" } ?? "nil")") }
            }
        }
        func top() -> UIViewController? {
            var top = web.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }
        call("first")
        try? await Task.sleep(for: .seconds(1))
        let first = top() as? UIAlertController
        note("the first message box is up: \(first?.title ?? "none")", ok: first?.title == "first")
        first?.presentingViewController?.dismiss(animated: true)   // leaving, unanswered
        call("second")
        try? await Task.sleep(for: .seconds(2))
        let second = top() as? UIAlertController
        note("the second one came up once the first had gone: \(second?.title ?? "none")", ok: second?.title == "second")
        ShackHeroic.shared().onEnded?(0)
        try? await Task.sleep(for: .seconds(1))
        note("Heroic's end answered both: \(answers.sorted())", ok: answers.count == 2 && answers.allSatisfy { $0.hasSuffix("[\"response\": 0]") })
        note("no dialog left over the app: \(top().map { String(describing: type(of: $0)) } ?? "none")", ok: !(top() is UIAlertController))
        let id = HeroicController.storeID("persist:gog")
        note("persist:gog's data store id is its name's: \(id)", ok: id == HeroicController.storeID("persist:gog") && id != HeroicController.storeID("persist:epic"))
        // A TV or monitor's controls: a click gives a field the focus, the keyboard types there and Return sends its form.
        _ = await js(web, """
            document.body.insertAdjacentHTML('beforeend', '<form id="tv" style="position:fixed;left:0;top:0;z-index:99999"><input id="tv1" style="width:200px;height:40px"><input id="tv2"></form>')
            window.tvSent = ''; document.getElementById('tv').addEventListener('submit', (e) => { e.preventDefault(); window.tvSent = document.getElementById('tv1').value })
            """)
        func put(_ script: String, _ key: String = "") async { _ = try? await web.callAsyncJavaScript(script, arguments: ["x": 50, "y": 20, "dx": 0, "dy": 0, "c": key], contentWorld: .page) }
        await put(HeroicTrackpad.clickScript)
        for key in ["A", "b", " ", "'", "x", "\u{7F}", "\r", "\t"] { await put(HeroicTrackpad.keyScript, key) }
        let typed = await js(web, "return [window.tvSent, document.activeElement.id].join('|')") as? String
        note("the controls' click and keys reach a field, Return its form, Tab the next: \(typed ?? "nothing")", ok: typed == "Ab '|tv2")
        _ = await js(web, "document.getElementById('tv').remove()")
        note(failed ? "heroic view FAILED" : "heroic view ok", ok: !failed)
    }
}
