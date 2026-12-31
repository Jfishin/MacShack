import SwiftUI
import UIKit
import notify

// The card over the game: on the TV or monitor that has the picture, else on the device. A view on top of the others for its
// five seconds, without a window or controller of its own: touches, keys, the pointer's lock and pads stay the game's.
@MainActor @objc final class AchievementOverlay: NSObject {
    private static var queue: AchievementQueue?
    private static var folder: URL?, app = 0
    private static let files = DispatchQueue(label: "macshack.achievements", qos: .utility)
    private static var look: (() -> Void)?

    // `device`: a view in the window that has the game; `notice`: posted by MacShack once a file is in `folder`.
    @objc(startWithFolder:notice:app:over:say:)
    static func start(folder: URL, notice: String, app: Int, over device: UIView, say: @escaping @Sendable (String) -> Void) {
        guard queue == nil else { return }
        let since = Date.now
        self.folder = folder
        self.app = app
        let cards = AchievementQueue { [weak device] card, picture in
            guard let device else { return }
            say("achievement card: \(card.id) \(card.progress == nil ? "unlocked" : card.count), \(picture == nil ? "a trophy" : "Steam's picture"), on the \(PlayDisplayView() == nil ? "device" : "TV or monitor")")
            await show(card, picture, over: device)
        }
        queue = cards
        let take: @Sendable () -> Void = {
            let new = AchievementCard.take(from: folder, app: app, since: since)
            if !new.isEmpty { DispatchQueue.main.async { new.forEach(cards.add) } }   // in their order
        }
        look = { files.async(execute: take) }
        var token: Int32 = 0
        notify_register_dispatch(notice, &token, files) { _ in take() }
        look?()   // clears what an earlier game left
    }

    static func show(_ card: AchievementCard, _ picture: CGImage?, over device: UIView, seconds: Double = 5) async {
        let screen = PlayDisplayView(), state = AchievementCardState(), look = AchievementLook.read(folder?.deletingLastPathComponent())   // the App Group
        guard let view = screen ?? device.window else { return }
        let moved = screen == nil ? look.place.intoCorner(view.safeAreaInsets) : .zero
        let host = UIHostingController(rootView: AchievementCardView(card: card, picture: picture, look: look, moved: moved, state: state))
        host.view.isUserInteractionEnabled = false
        PlayOverlay.place(host, on: view, scale: screen == nil ? 1 : max(1, view.bounds.height / 600))
        if screen == nil {
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if !look.overControls, let pad = TouchControlsView.shown, pad.window == view, let game = pad.superview {   // both fill the screen
                host.view.layer.zPosition = 0
                game.insertSubview(host.view, belowSubview: pad)
            }
        }
        try? await Task.sleep(for: .seconds(0.05))   // drawn once, so that it slides in
        state.up = true
        try? await Task.sleep(for: .seconds(seconds))
        state.up = false
        try? await Task.sleep(for: .seconds(0.4))
        host.view.removeFromSuperview()
    }

    // The launch option (docs/using-macshack.md): a made-up unlock and a made-up step, the way MacShack leaves real ones. Steam
    // hears nothing of them.
    @objc static func test() {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made: [[String: Any]] = [
            ["achievement_id": "TEST_UNLOCK", "appid": app, "name": "Test achievement", "description": "Made up by MacShack Play. Nothing was unlocked.", "achieved": true],
            ["achievement_id": "TEST_STEP", "appid": app, "name": "Test progress", "achieved": false, "current_progress": 3, "max_progress": 10],
        ]
        for (i, one) in made.enumerated() {
            let name = String(format: "%013lld-test%d.json", Int64(Date.now.timeIntervalSince1970 * 1000), i)
            try? JSONSerialization.data(withJSONObject: one).write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        look?()
    }
}

extension AchievementLook.Place {
    // Out of the safe area: an iPhone on its side keeps 62 points free at both sides for the island, which is in the middle of
    // one and not at a corner. There 24 points from the side, as the screen's corners are round, else the margin; the margin
    // from the bottom.
    func intoCorner(_ safe: UIEdgeInsets) -> CGSize {
        let side = max(0, (isLeft ? safe.left : safe.right) - 8)
        return CGSize(width: isLeft ? -side : side, height: isTop ? 0 : safe.bottom)
    }
}
