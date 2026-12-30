// Mac check of the way from Steam's toast to MacShack Play's card: the file MacShack leaves (ShackSteamWebLeaveCard) and what Play
// makes of it (play/AchievementCards.swift): order, several at once, leftovers, another game's, odd text, bad picture addresses
// and servers; then Settings' corner and look, and where a card goes beside the on-screen pad. No network: a stand-in answers for Steam's.
//   clang -fobjc-arc -Ihost -c host/ShackSteamWeb.m -o /tmp/web.o && swiftc -parse-as-library -import-objc-header host/ShackSteamWeb.h \
//     play/AchievementCards.swift host/probe/test_achievement_cards.swift /tmp/web.o -o /tmp/t && /tmp/t     (expect `achievement cards ok`)
import AppKit

final class StandIn: URLProtocol {
    nonisolated(unsafe) static var asked: [String] = []
    static let png: Data = {
        let one = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return one.representation(using: .png, properties: [:])!
    }()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!, path = url.path
        Self.asked.append(url.absoluteString)
        func answer(_ code: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse { HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)! }
        switch path {
        case "/slow": return
        case "/moved":
            let to = answer(302, ["Location": "https://example.com/other"])
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://example.com/other")!), redirectResponse: to)
            client?.urlProtocol(self, didReceive: to, cacheStoragePolicy: .notAllowed)
        case "/large", "/larger":
            client?.urlProtocol(self, didReceive: answer(200, path == "/large" ? ["Content-Length": "3000000"] : [:]), cacheStoragePolicy: .notAllowed)
            for _ in 0..<3 { client?.urlProtocol(self, didLoad: Data(count: 1_000_000)) }
        default:
            client?.urlProtocol(self, didReceive: answer(path == "/gone" ? 404 : 200), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: path == "/text" ? Data("<html>".utf8) : Self.png)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct Check {
    nonisolated(unsafe) static var failed = false
    static func check(_ ok: Bool, _ what: String) { if !ok { failed = true; print("FAILED: \(what)") } }
    static func json(_ more: [String: Any]) -> String {
        let all: [String: Any] = ["ui": 4, "show": true, "achievement_id": "A", "appid": 480, "name": "Name", "achieved": true].merging(more) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: all), as: UTF8.self)
    }
    static func card(_ more: [String: Any]) -> AchievementCard? { AchievementCard(Data(json(more).utf8)) }

    @MainActor static func main() async {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), start = Date.now
        func leave(_ more: [String: Any], _ kind: String = "notification") -> Bool { ShackSteamWebLeaveCard("\(kind) \(json(more))", folder, "com.example.macshack.test") }
        func take(app: Int = 480, since: Date = start, now: Date = .now) -> [String] { AchievementCard.take(from: folder, app: app, since: since, now: now).map(\.id) }
        func left() -> Int { (try? fm.contentsOfDirectory(atPath: folder.path).count) ?? 0 }

        // Files: in order, once; nothing from Steam's other event or with Steam's switch off.
        check(take().isEmpty, "no folder yet")
        for i in 0..<12 { check(leave(["achievement_id": "\(i)"]), "left \(i)") }
        check(!leave([:], "event") && !leave(["show": false]) && !leave(["show": NSNull()]) && !ShackSteamWebLeaveCard("notification {oops", folder, "x"), "no card")
        check(left() == 12 && take() == (0..<12).map(String.init) && left() == 0 && take().isEmpty, "in order, once")
        // Leftovers: from before this game's start, too old, another game's, not one of ours. All gone after.
        _ = leave([:])
        check(take(since: .now.addingTimeInterval(1)).isEmpty && left() == 0, "from before the start")
        _ = leave([:])
        check(take(now: .now.addingTimeInterval(31)).isEmpty && left() == 0, "too old")
        _ = leave([:]); _ = leave(["appid": 570])
        check(take() == ["A"] && left() == 0, "another game's")
        _ = leave(["appid": 570])
        check(take(app: 0) == ["A"], "a game without a known id")
        try! Data(json([:]).utf8).write(to: folder.appendingPathComponent("odd.json"))
        try! Data(count: 1 << 17).write(to: folder.appendingPathComponent("\(Int(Date.now.timeIntervalSince1970 * 1000))-large.json"))
        try! Data("{".utf8).write(to: folder.appendingPathComponent("\(Int(Date.now.timeIntervalSince1970 * 1000))-torn.json"))
        check(take().isEmpty && left() == 0, "odd files")
        try? fm.removeItem(at: folder)

        // The line the iPad logged (2026-12-29), and what a card says.
        let real = AchievementCard(Data(#"{"ui":4,"achievement_id":"ACH_10_BUY_TOWER_CANNON","appid":4352900,"name":"Fire In The Hole","description":"Unlock the Cannoneer","image_url":"https://shared.steamstatic.com/community_assets/images/apps/4352900/7917662525ff0bd9672b89208987fc54ba32c8a2.jpg","achieved":true,"rtime_unlocked":1798594223,"min_progress":0,"current_progress":0,"max_progress":0,"global_achieved_pct":95.5999984741211}"#.utf8))
        check(real?.name == "Fire In The Hole" && real?.detail == "Unlock the Cannoneer" && real?.progress == nil && real?.app == 4352900 && real?.picture != nil, "a real one")
        let step = card(["achieved": false, "min_progress": 0, "current_progress": 3, "max_progress": 10])
        check(step?.progress == 0.3 && step?.count == "3/10", "progress: \(step?.count ?? "none")")
        check(card(["achieved": false, "min_progress": 10, "current_progress": 99, "max_progress": 20])?.progress == 1, "past the end")
        check(card(["achieved": false, "current_progress": -5, "max_progress": 20])?.progress == 0, "before the start")
        check(card(["achieved": false, "max_progress": 0]) == nil && card(["achieved": false, "min_progress": 5, "max_progress": 5]) == nil, "neither unlocked nor under way")
        // Text: one line, no control characters, cut; other scripts and joined emoji whole.
        check(card(["name": " a\nb\t\u{0}\u{1b}[31m  c\u{2028}d "])?.name == "a b [31m c d", "one line")
        check(card(["name": "实绩 إنجاز 👩‍👩‍👧‍👦 %@ <b>**x**</b>"])?.name == "实绩 إنجاز 👩‍👩‍👧‍👦 %@ <b>**x**</b>", "any language, plain")
        check(card(["name": String(repeating: "é", count: 5000)])?.name.count == 100 && card(["description": String(repeating: "x", count: 5000)])?.detail.count == 300, "cut")
        check(card(["name": "e" + String(repeating: "\u{301}", count: 50_000)])!.name.unicodeScalars.count <= 800, "stacked accents")
        check(card(["name": ""])?.name == "A" && card(["name": 7])?.name == "A" && card(["name": "", "achievement_id": ""]) == nil, "no name")

        // Pictures: https and Steam's hosts only.
        for bad in ["http://shared.steamstatic.com/a.jpg", "https://example.com/a.jpg", "https://steamstatic.com.example.com/a", "https://evilsteamstatic.com/a", "file:///etc/hosts",
                    "https://shared.steamstatic.com@example.com/a", "https://u:p@shared.steamstatic.com/a", "https://shared.steamstatic.com:8443/a", "https://127.0.0.1/a", "data:image/png;base64,AA", "", "::"] {
            check(card(["image_url": bad])?.picture == nil && card(["image_url": bad]) != nil, "address refused, card kept: \(bad)")
        }
        check(card(["image_url": "HTTPS://CDN.Akamai.SteamStatic.com/a.jpg"])?.picture != nil && card(["image_url": "https://steamcdn-a.akamaihd.net/a.jpg"])?.picture != nil, "Steam's hosts")
        func load(_ path: String) async -> CGImage? {
            let settings = URLSessionConfiguration.ephemeral
            settings.protocolClasses = [StandIn.self]
            return await AchievementPicture.load(URL(string: "https://shared.steamstatic.com" + path), within: 0.5, settings)
        }
        let good = await load("/good")
        check(good != nil && good!.width <= 256, "a picture, no larger than needed")
        for path in ["/gone", "/moved", "/large", "/larger", "/text"] { let got = await load(path); check(got == nil, "no picture: \(path)") }
        check(!StandIn.asked.contains { $0.contains("example.com") }, "no redirect followed")
        let before = Date.now, slow = await load("/slow"), took = Date.now.timeIntervalSince(before)
        check(slow == nil && took < 1, "a slow one is not waited for: \(took)")

        // Cards: one at a time, in order; a step not shown yet makes room for the next; a flood is cut.
        var shown: [String] = [], now = 0, most = 0
        let queue = AchievementQueue(load: { _ in nil }) { card, _ in
            now += 1; most = max(most, now)
            shown.append(card.id + card.count)
            try? await Task.sleep(for: .milliseconds(20))
            now -= 1
        }
        func waitUntil(_ count: Int) async { for _ in 0..<100 where shown.count < count { try? await Task.sleep(for: .milliseconds(20)) }; try? await Task.sleep(for: .milliseconds(100)) }
        for one in [card(["achievement_id": "1"]), card(["achievement_id": "2"]), card(["achievement_id": "P", "achieved": false, "current_progress": 1, "max_progress": 9]), card(["achievement_id": "3"]),
                    card(["achievement_id": "P", "achieved": false, "current_progress": 2, "max_progress": 9])] { queue.add(one!) }
        await waitUntil(4)
        check(shown == ["1", "2", "P2/9", "3"] && most == 1, "one at a time, in order: \(shown)")
        shown = []
        for i in 0..<200 { queue.add(card(["achievement_id": "\(i)"])!) }
        await waitUntil(20)
        check(shown == (0..<20).map(String.init), "a flood: \(shown.count)")
        shown = []
        queue.add(card([:])!)
        await waitUntil(1)
        check(shown == ["A"], "and on after it")

        // Settings: nothing kept, each value there and back, and what is missing, unknown or torn is as MacShack has it, each by itself.
        let group = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), kept = group.appendingPathComponent("achievement-card.json")
        try! fm.createDirectory(at: group, withIntermediateDirectories: true)
        func look(_ json: String) -> String { try! Data(json.utf8).write(to: kept); let l = AchievementLook.read(group); return "\(l.place) \(l.style)" }
        check(AchievementLook.read(nil) == AchievementLook() && AchievementLook.read(group) == AchievementLook(), "nothing kept")
        for place in AchievementLook.Place.allCases { for style in AchievementLook.Style.allCases {
            var one = AchievementLook()
            one.place = place; one.style = style
            one.write(group)
            check(AchievementLook.read(group) == one, "\(place) \(style)")
        } }
        check(look("{}") == "topRight standard" && look("") == "topRight standard" && look("[1]") == "topRight standard" && look(#"{"place":"#) == "topRight standard", "missing or torn")
        check(look(#"{"place":"middle","style":"glass"}"#) == "topRight glass" && look(#"{"place":"bottomLeft","style":"neon","size":3}"#) == "bottomLeft standard", "unknown")
        check(look(#"{"place":7,"style":null}"#) == "topRight standard" && look(#"{"style":"blue"}"#) == "topRight blue", "odd")
        try? fm.removeItem(at: group)

        // Beside the pad: a corner stays one with nothing there; at the top always; at the bottom the edge, the side, then the top.
        let size = AchievementLook.Place.card
        func goes(_ place: AchievementLook.Place, _ area: CGRect, _ pad: [CGRect]) -> CGRect {
            let m = AchievementLook.Place.margin, by = place.moved(in: area, clearOf: pad)
            return CGRect(x: place.isLeft ? area.minX + m : area.maxX - m - size.width, y: place.isTop ? area.minY + m : area.maxY - m - size.height, width: size.width, height: size.height).offsetBy(dx: by.width, dy: by.height)
        }
        let wide = CGRect(x: 0, y: 0, width: 1000, height: 700), low = CGRect(x: 0, y: 560, width: 200, height: 140)
        for place in AchievementLook.Place.allCases { check(place.moved(in: wide, clearOf: []) == .zero, "alone: \(place)") }
        check(AchievementLook.Place.topLeft.moved(in: wide, clearOf: [wide]) == .zero && AchievementLook.Place.topRight.moved(in: wide, clearOf: [wide]) == .zero, "the top stays")
        check(goes(.bottomLeft, wide, [low]).minX == 204 && goes(.bottomLeft, wide, [low]).maxY == 684, "inward along the edge: \(goes(.bottomLeft, wide, [low]))")
        check(goes(.bottomRight, wide, [low]).maxX == 984, "the other side is free")
        let edge = CGRect(x: 0, y: 500, width: 1000, height: 200)
        check(goes(.bottomRight, wide, [edge]).maxX == 984 && goes(.bottomRight, wide, [edge]).maxY <= 496, "up its side: \(goes(.bottomRight, wide, [edge]))")
        let sides = [edge, CGRect(x: 0, y: 0, width: 200, height: 700)], over = goes(.bottomLeft, wide, sides)
        check(over.minX >= 204 && over.minY == 16, "then from the top: \(over)")
        check(goes(.bottomLeft, wide, [wide]) == goes(.topLeft, wide, []), "nowhere: the corner above")
        check(goes(.bottomLeft, CGRect(x: 0, y: 0, width: 200, height: 60), [wide]).width == size.width, "a tiny screen")
        print(failed ? "achievement cards FAILED" : "achievement cards ok")
        exit(failed ? 1 : 0)
    }
}
