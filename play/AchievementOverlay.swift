import SwiftUI
import UIKit
import notify

struct AchievementCardView: View {
    let card: AchievementCard, picture: CGImage?, state: AchievementOverlay.State
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill().saturation(card.progress == nil ? 1 : 0) }
                else { Image(systemName: "trophy.fill").font(.system(size: 26)).foregroundStyle(.yellow) }
            }
            .frame(width: 56, height: 56).background(.white.opacity(0.08)).clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: card.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                if let progress = card.progress {
                    HStack(spacing: 8) {
                        ProgressView(value: progress).tint(.blue)
                        Text(verbatim: card.count).font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                } else if !card.detail.isEmpty {
                    Text(verbatim: card.detail).font(.system(size: 13)).lineLimit(2).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(width: 330)
        .background(Color(white: 0.09).opacity(0.95), in: .rect(cornerRadius: 16))   // no glass: that would read the game's picture back
        .clipShape(.rect(cornerRadius: 16))   // stacked accents reach out of their line
        .environment(\.colorScheme, .dark)
        .opacity(state.up ? 1 : 0)
        .offset(x: state.up ? 0 : 30)
        .animation(.easeOut(duration: 0.3), value: state.up)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)   // the on-screen pad's buttons are at the bottom
    }
}

// The card over the game: on the TV or monitor that has the picture, else on the device. A view on top of the others for its
// five seconds, without a window or controller of its own: touches, keys, the pointer's lock and pads stay the game's.
@MainActor @objc final class AchievementOverlay: NSObject {
    @Observable final class State { var up = false }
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
        let screen = PlayDisplayView(), state = State()
        guard let view = screen ?? device.window else { return }
        let host = UIHostingController(rootView: AchievementCardView(card: card, picture: picture, state: state))
        host.view.isUserInteractionEnabled = false
        PlayOverlay.place(host, on: view, scale: screen == nil ? 1 : max(1, view.bounds.height / 600))
        if screen == nil { host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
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
