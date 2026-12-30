import Foundation
import ImageIO

// Steam's achievements over a game. MacShack leaves what Steam's page says of each as a file in the App Group
// (ShackSteamWebLeaveCard) and Play shows them one after another (AchievementOverlay). Names, descriptions and picture
// addresses come from outside: text is plain and cut to length, a picture only from Steam's own hosts.
struct AchievementCard: Equatable {
    let id: String, app: Int, name: String, detail: String
    let progress: Double?, count: String   // nil, "": unlocked; else how far, 0...1, and "3/10"
    let picture: URL?

    // nil: no achievement, or one that is neither unlocked nor under way.
    init?(_ json: Data) {
        guard let said = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        func number(_ key: String) -> Double { (said[key] as? NSNumber)?.doubleValue ?? 0 }
        id = said["achievement_id"] as? String ?? ""
        app = (said["appid"] as? NSNumber)?.intValue ?? 0
        let title = Self.plain(said["name"], 100)
        name = title.isEmpty ? Self.plain(id, 100) : title
        detail = Self.plain(said["description"], 300)
        picture = Self.pictureURL(said["image_url"] as? String ?? "")
        if said["achieved"] as? Bool == true {
            progress = nil
            count = ""
        } else {   // as Steam's own toast reckons
            let least = number("min_progress"), now = number("current_progress"), most = number("max_progress")
            guard most > least else { return nil }
            progress = min(max((now - least) / (most - least), 0), 1)
            let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            count = "\(now.formatted(style))/\(most.formatted(style))"
        }
        if name.isEmpty { return nil }
    }

    // One line, without control characters, cut to `most` characters.
    static func plain(_ text: Any?, _ most: Int) -> String {
        let shown = String(String.UnicodeScalarView((text as? String ?? "").unicodeScalars.prefix(most * 8).map {
            $0.properties.isWhitespace ? " " : $0
        }.filter { $0.properties.generalCategory != .control }))
        return String(shown.split(separator: " ").joined(separator: " ").prefix(most))
    }

    static func pictureURL(_ text: String) -> URL? {
        guard let url = URLComponents(string: text), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), host.hasSuffix(".steamstatic.com") || host == "steamcdn-a.akamaihd.net" else { return nil }
        return url.url
    }

    // What waits in `folder`, in its order, and gone from there. Not shown: what is from before `since` (this game's start)
    // or older than 30 s, and another game's (`app` 0: this one's is not known).
    static func take(from folder: URL, app: Int, since: Date, now: Date = .now) -> [AchievementCard] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return files.compactMap { file in
            defer { try? fm.removeItem(at: file) }
            guard let ms = Double(file.lastPathComponent.prefix(13)), let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1 << 16 else { return nil }
            let at = Date(timeIntervalSince1970: (ms + 1) / 1000)   // its name has whole milliseconds: the end of that one
            guard at >= since, now.timeIntervalSince(at) < 30, let json = try? Data(contentsOf: file), let card = AchievementCard(json) else { return nil }
            return app == 0 || card.app == app ? card : nil
        }
    }
}

// Where the card sits and how it looks: MacShack's Settings (host/AchievementSettings.swift) keep it in the App Group, Play reads
// it for each card. What is missing or unknown there is as MacShack has it.
struct AchievementLook: Codable, Hashable {
    enum Place: String, Codable, CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }
    enum Style: String, Codable, CaseIterable { case standard, glass, blue }
    var place = Place.topRight, style = Style.standard

    init() {}
    init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        place = (try? kept.decode(Place.self, forKey: .place)) ?? place
        style = (try? kept.decode(Style.self, forKey: .style)) ?? style
    }
    private static func file(_ group: URL) -> URL { group.appendingPathComponent("achievement-card.json") }
    static func read(_ group: URL?) -> AchievementLook {
        group.flatMap { try? Data(contentsOf: file($0)) }.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? AchievementLook()
    }
    func write(_ group: URL?) {
        guard let group else { return }
        try? JSONEncoder().encode(self).write(to: Self.file(group), options: .atomic)
    }
}

extension AchievementLook.Place {
    static let card = CGSize(width: 330, height: 80), margin = 16.0
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }

    // How far from its corner of `area` the card goes to be clear of `controls`, the on-screen pad's. At the top nowhere. At the
    // bottom the first free place: inward along the edge (an iPad has one between the d-pad and the right stick), up its own side,
    // then anywhere from the top down, so that the middle of the game comes last. None: the top corner of its side.
    func moved(in area: CGRect, clearOf controls: [CGRect]) -> CGSize {
        guard !isTop else { return .zero }
        let inside = area.insetBy(dx: Self.margin, dy: Self.margin), far = max(0, inside.width - Self.card.width), high = max(0, inside.height - Self.card.height)
        let corner = CGRect(origin: CGPoint(x: isLeft ? inside.minX : inside.maxX - Self.card.width, y: inside.maxY - Self.card.height), size: Self.card)
        let ins = stride(from: 0, through: far, by: 4).map { isLeft ? $0 : -$0 }, ups = stride(from: 0, through: high, by: 4).map { -$0 }
        func free(_ x: Double, _ y: Double) -> Bool {
            let its = corner.offsetBy(dx: x, dy: y).insetBy(dx: -4, dy: -4)
            return !controls.contains { $0.intersects(its) }
        }
        if let x = ins.first(where: { free($0, 0) }) { return CGSize(width: x, height: 0) }
        if let y = ups.first(where: { free(0, $0) }) { return CGSize(width: 0, height: y) }
        for y in ups.reversed() { if let x = ins.first(where: { free($0, y) }) { return CGSize(width: x, height: y) } }
        return CGSize(width: 0, height: -high)
    }
}

// One picture: no redirects, 1 MB at most, and not a moment longer than asked. nil: the card shows a trophy.
final class AchievementPicture: NSObject, URLSessionDataDelegate {
    private var data = Data(), done: CheckedContinuation<Data?, Never>?
    private static let most = 1 << 20

    static func load(_ url: URL?, within seconds: Double = 1.5, _ settings: URLSessionConfiguration = .ephemeral) async -> CGImage? {
        guard let url else { return nil }
        let one = AchievementPicture(), queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        settings.httpCookieStorage = nil
        let session = URLSession(configuration: settings, delegate: one, delegateQueue: queue), task = session.dataTask(with: url)
        let data = await withCheckedContinuation { go in
            one.done = go
            task.resume()
            session.finishTasksAndInvalidate()
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { task.cancel() }
        }
        return data.flatMap(small)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler go: @escaping (URLSession.ResponseDisposition) -> Void) {
        go((r as? HTTPURLResponse)?.statusCode == 200 && r.expectedContentLength <= Self.most ? .allow : .cancel)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive more: Data) {
        data.append(more)
        if data.count > Self.most { dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler go: @escaping (URLRequest?) -> Void) { go(nil) }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        done?.resume(returning: error == nil ? data : nil)
        done = nil
    }

    // Decoded no larger than the card needs it.
    static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = about[kCGImagePropertyPixelWidth] as? Int, let h = about[kCGImagePropertyPixelHeight] as? Int, max(w, h) <= 4096 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary)
    }
}

// One card at a time, in order; each one's picture is on its way from the moment the card is known.
@MainActor final class AchievementQueue {
    private var waiting: [(card: AchievementCard, picture: Task<CGImage?, Never>)] = []
    private var busy = false
    private let show: (AchievementCard, CGImage?) async -> Void
    private let load: @Sendable (URL?) async -> CGImage?

    init(load: @escaping @Sendable (URL?) async -> CGImage? = { await AchievementPicture.load($0) }, show: @escaping (AchievementCard, CGImage?) async -> Void) {
        self.load = load
        self.show = show
    }
    func add(_ card: AchievementCard) {
        let load = load, next = (card: card, picture: Task { await load(card.picture) })
        // A step that nobody saw yet makes room for what came of it. More than 20 waiting is 100 s of cards: the rest is dropped.
        if let i = waiting.firstIndex(where: { $0.card.progress != nil && $0.card.id == card.id }) { waiting[i] = next }
        else if waiting.count < 20 { waiting.append(next) }
        guard !busy else { return }
        busy = true
        Task {
            while !waiting.isEmpty {
                let one = waiting.removeFirst()
                await show(one.card, await one.picture.value)
            }
            busy = false
        }
    }
}
