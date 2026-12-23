import SwiftUI
import UIKit

// "Set up Heroic Games Launcher": who made each piece first, then the download (HeroicKit.install). Opened by the first
// screen's Heroic button while the kit is missing; done opens Heroic.
struct HeroicSetupView: View {
    let close: () -> Void
    let done: () -> Void
    @State private var step: String?      // the running step; nil when idle
    @State private var failure: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(HeroicKit.credits) { credit in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(credit.piece).font(.headline)
                            Text("\(credit.maker) · \(credit.license)").font(.subheadline).foregroundStyle(.secondary)
                            Link(credit.link.absoluteString, destination: credit.link).font(.footnote)
                        }
                        .padding(.vertical, 2)
                    }
                } header: { Text("Who made what") } footer: {
                    Text("Heroic Games Launcher for Mac, packaged for iOS by MacShack. Unofficial: report problems to MacShack, not to the Heroic team. Heroic, gogdl, legendary and their libraries come in MacShack's Heroic kit (GPL-3.0, source in heroic-kit/). Node.js comes from nodejs.org. None of them is built into the MacShack app.")
                }
                Section {
                    if let step {
                        HStack(spacing: 12) { ProgressView(); Text(step) }
                        Button("Cancel") { task?.cancel() }
                    } else {
                        if let failure { Text(failure).foregroundStyle(.secondary) }
                        Button(failure == nil ? "Set up Heroic Games Launcher" : "Try again", action: start)
                    }
                } header: { Text("Heroic Games Launcher") } footer: {
                    Text("Downloads about 60 MB and needs 500 MB free while it sets up. GOG, Epic and Amazon games.")
                }
            }
            .themed()
            .navigationTitle("Heroic Games Launcher")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark", action: leave) } }
        }
        .padHandler { press in   // B closes the page, as in Settings
            guard press == .b else { return false }
            leave()
            return true
        }
    }

    private func start() {
        guard task == nil else { return }
        failure = nil
        step = "Starting"
        task = Task {
            UIApplication.shared.isIdleTimerDisabled = true   // the screen stays on while it downloads
            do {
                try await HeroicKit.install { step = $0 }
                step = nil
                task = nil
                UIApplication.shared.isIdleTimerDisabled = false
                // Closed (or cancelled) while the last steps ran: the install may finish, but Heroic does not open.
                if !Task.isCancelled { done() }
                return
            } catch {
                failure = Task.isCancelled ? nil : error.localizedDescription
            }
            step = nil
            task = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func leave() {
        task?.cancel()
        close()
    }
}
