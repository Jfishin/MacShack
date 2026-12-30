import SwiftUI

// The desktop's Settings window: a sidebar of panes (search, the MacShack card, grouped panes) beside today's settings,
// one pane at a time, in SettingsLayout's look (DesktopSettingsLayout.swift). Classic Settings (SettingsView) shows the
// same sections in one long list.
struct DesktopSettings: View, Equatable {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pane: SettingsPane
    let setUpSteam: (SteamSetup.Mode) -> Void
    @State private var windowsShown = false   // MacShack Play installed, or Windows games set up: read on appear, not per redraw

    init(pane: Binding<SettingsPane>, setUpSteam: @escaping (SteamSetup.Mode) -> Void) {
        _pane = pane
        self.setUpSteam = setUpSteam
    }

    // The pane is all that comes from outside (setUpSteam always opens the same setup cover).
    nonisolated static func == (a: DesktopSettings, b: DesktopSettings) -> Bool {
        MainActor.assumeIsolated { a.pane == b.pane }
    }

    var body: some View {
        SettingsLayout(pane: $pane, shown: { $0 != .windows || windowsShown },
                       cardStatus: cardStatus(identity: app.certificateReady, pairing: app.pairingReady)) {
            NavigationStack {
                detail(pane)
                    .toolbar(.hidden, for: .navigationBar)   // the layout names the pane; pushed pages (a log) get a bar
                    .containerBackground(.clear, for: .navigation)   // the window's gray, not the stack's own black
            }
            .id(pane)   // a new pane starts at its root
        }
        .onChange(of: scenePhase, initial: true) { _, phase in   // MacShack Play may be installed while MacShack is away
            if phase == .active { windowsShown = WindowsSetup.playInstalled || WindowsSetup.stamp != nil }
        }
    }

    // MARK: Panes

    @ViewBuilder private func detail(_ p: SettingsPane) -> some View {
        switch p {
        case .steam: PaneForm { SteamBigPictureSection(); AchievementSection(group: WindowsSetup.group); SteamClientSection(setUpSteam: setUpSteam) }
        case .games: PaneForm { GameDefaultsSection(); ControllerLayoutSection(); PointerSettings(); ExternalDriveSection(); AdvancedSection() }
        case .windows: PaneForm { WindowsGamesSections() }
        case .desktop: PaneForm { DesktopDockPane() }
        case .jit: JITSigningView().contentMargins(.top, 0, for: .scrollContent)
        case .logs: LogBrowser().scrollContentBackground(.hidden).contentMargins(.top, 0, for: .scrollContent)
        case .device:
            PaneForm {
                HardwareSection()
                Section { LabeledContent("MacShack", value: Self.version) }
            }
        }
    }

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
}
