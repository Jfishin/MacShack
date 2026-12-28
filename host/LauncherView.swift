import SwiftUI
import GameController

// Wires the first screen (host/Launcher.swift) to MacShack. Local Games (HomeView) and Settings take its place rather than
// sit over it: Steam's AppKit shim replaces the window's root view controller, and a presented page would stay on
// top. Steam setup (missing or not current Steam) covers everything, then Big Picture opens. In desktop mode the desktop
// (DesktopScreen) is the first screen: Local Games and Settings are its windows, Steam and Heroic still take the screen.
struct LauncherView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellSettings.self) private var shell
    @Environment(PadNav.self) private var pad
    @Environment(Appearance.self) private var look
    @Environment(\.scenePhase) private var scenePhase
    private let display = DeskDisplay.shared   // a TV or monitor for the desktop
    @State private var page: Page?
    @State private var desk = LauncherView.newDesk()   // here, so the windows are still there when Steam or Heroic gives the screen back
    @State private var status = LauncherView.menuStatus()
    @State private var setupMode: SteamSetup.Mode?   // SteamSetupView over the launcher
    @State private var quitter = GameOverlayModel()   // Quit Steam while a pinned game has the screen
    @State private var bootAfterSetup = false   // Big Picture once the setup cover is gone
    enum Page { case games, settings, windowsGames, heroic, heroicSetup }

    // desktop: MacShack opens on the desktop, where Local Games and Settings are windows.
    init(start: Page?, desktop: Bool = false) {
        guard desktop, let start, start != .heroic, start != .heroicSetup else { _page = State(initialValue: start); return }
        let desk = Self.newDesk()
        Self.route(start, desk: desk)
        _desk = State(initialValue: desk)
    }

    // Files sees the App Group (shared home, Windows, Steam's library) whichever way the desktop is made.
    private static func newDesk() -> DesktopState {
        let desk = DesktopState()
        desk.fileRoots.group = WindowsSetup.group; ScreenPointer.group = WindowsSetup.group
        return desk
    }

    var body: some View {
        Group {
            switch page {
            case nil:
                Group {
                    // From the tap until Steam's own screen replaces MacShack's (or it fails), and while Steam runs: only
                    // "Starting Steam…". The desktop or first screen (pictures, glass, window contents) is let go before
                    // Steam takes the screen, so games get that memory; `desk` keeps where the windows were.
                    if app.steamOnScreen {
                        starting.background { if let view = display.view { DeskOnMonitor(screen: view, content: there(starting)) } }
                    } else if shell.mode == .desktop, let view = display.view, !display.here {
                        DeskOnMonitor(screen: view, press: { pad.dispatch($0) }, useHere: { display.here = true }, content: there(desktop))
                            .ignoresSafeArea()
                            .statusBarHidden()
                            .persistentSystemOverlays(.hidden)
                            .defersSystemGestures(on: .all)
                    } else if shell.mode == .desktop {
                        desktop.overlay(alignment: .top) {
                            if display.view != nil {
                                Button("Show on Connected Screen") { display.here = false }.buttonStyle(.glass).controlSize(.small).padding(.top, 4)
                            }
                        }
                    } else {
                        LauncherScreen(steamReady: AppModel.steamClientReady, heroicReady: HeroicKit.installedDir != nil,
                                       bigPicture: { launch(.steam) }, heroic: { launch(.heroic) }, localGames: { page = .games }, settings: { page = .settings },
                                       desktop: { shell.mode = .desktop })
                    }
                }
                .environment(\.padActive, setupMode == nil)   // Steam setup covers the screen: no presses behind it
                // Errors raised here (Big Picture did not start, Steam or Heroic can't open again) have no other place.
                // The desktop shows them as a card under its menu bar instead (DeskNotice), which doesn't block it.
                .alert("Something went wrong", isPresented: Binding(get: { app.error != nil && shell.mode != .desktop },
                                                                    set: { if !$0 { app.error = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: { Text(app.error ?? "") }
            case .games: HomeView(close: { app.error = nil; page = nil })   // the page has shown it: no alert as well
            case .settings: SettingsView(close: { page = nil }, setUpSteam: { page = nil; setupMode = $0 }, windowsGames: { page = .windowsGames })
            case .windowsGames: WindowsGamesView(close: { page = nil })
            // Heroic Games Launcher: its own screens until it quits; a reason it ended badly shows on the first screen.
            case .heroic:
                HeroicView(kit: HeroicKit.kitDir, node: HeroicKit.nodeBinary,
                           close: { message in
                               page = nil
                               if let message { app.error = HeroicKit.plainWords(message) }   // none: what went wrong behind Heroic stays
                           })
                    .ignoresSafeArea()
            case .heroicSetup: HeroicSetupView(close: { page = nil }, done: { page = nil; launch(.heroic) })
            }
        }
        .modifier(AddGameFlow())
        // The size too: between a small window and the whole screen the margin can stay the same.
        .onGeometryChange(for: [CGFloat].self) { [$0.size.width, $0.size.height, $0.safeAreaInsets.top] } action: { _ in Self.clearStatusBar() }
        // The desktop's windows follow the system's light or dark mode (its menu bar and dock stay dark over the picture).
        .preferredColorScheme(page == nil && shell.mode == .desktop ? nil : .dark)
        .onChange(of: app.openPage, initial: true) { _, wanted in   // initial: asked for before this view appeared (onboarding)
            guard let wanted else { return }
            if shell.mode == .desktop, wanted != .heroic, wanted != .heroicSetup {
                page = nil
                Self.route(wanted, desk: desk)
            } else {
                page = wanted
            }
            app.openPage = nil
        }
        .onChange(of: wantsScreen, initial: true) { _, on in display.keep(on) }
        .onChange(of: app.scans) { _, n in desk.scans = n }
        // The external drives: looked for while MacShack is in front; Files and the pins show what is found (DesktopState).
        .task(id: scenePhase) { if scenePhase == .active { await app.watchDrive() } }
        .onChange(of: DriveSight(app), initial: true) { _, now in
            desk.fileRoots.drives = now.drives
            desk.driveGames = now.games
            desk.away = now.awayGames
        }
        .onChange(of: desk.pins.all, initial: true) { _, all in
            app.pinsAre(Set(all.compactMap { $0.kind == .local ? $0.url(desk.fileRoots)?.path : nil }))
        }
        .onAppear {
            desk.addFromDrive = { [app] in app.addFromDrive($1, in: $0, done: $2) }
            app.unpin = { [desk] games in
                for pin in desk.pins.all where pin.kind == .local ? pin.url(desk.fileRoots).map({ games.contains($0.path) }) == true
                    : pin.kind == .steam && games.contains(where: pin.path.hasPrefix) { desk.pins.remove(pin) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in status = Self.menuStatus() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in status = Self.menuStatus() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in status = Self.menuStatus() }
        .fullScreenCover(item: $setupMode, onDismiss: { if bootAfterSetup { bootAfterSetup = false; afterSetup() } }) { mode in
            SteamSetupView(mode: mode, done: { bootAfterSetup = true; setupMode = nil }, close: { setupMode = nil })
                .background(LauncherBackground())
                .preferredColorScheme(.dark)
        }
    }

    // MARK: What the first screen is made of, here or on a TV or monitor

    private var desktop: some View {
        DesktopScreen(state: desk, status: status, notice: Binding { app.error } set: { app.error = $0 },
                      launch: launch, play: play) { window in
            switch window {
            case .games: LocalGamesWindow()
            // equatable: a window drag redraws the desktop, not the Settings panes (they read files)
            case .settings: DesktopSettings(pane: $desk.pane, setUpSteam: { setupMode = $0 }).equatable()
            default: EmptyView()
            }
        }
        .environment(\.unthemed, true)
    }
    @ViewBuilder private var starting: some View {
        if let game = app.silentGame {   // a pinned game: Steam has no screen of its own
            SilentSteamScreen(title: game.title, text: game.text, playing: game.playing, quitting: quitter.quitting && !app.handingOver,
                              stuck: quitter.showForceQuit, opening: app.handingOver, openNow: app.canOpenNow ? { app.canOpenNow = false } : nil,
                              quit: { app.stopFollowing(); quitter.quit() }, forceQuit: quitter.forceQuit)
        } else {
            SteamStarting()
        }
    }
    // That screen's views are not under this one, so they are given MacShackApp's objects again.
    private func there(_ content: some View) -> some View {
        content.environment(app).environment(pad).environment(look).environment(shell).tint(look.accent)
            .environment(\.padActive, setupMode == nil)
    }
    private var wantsScreen: Bool { shell.mode == .desktop && shell.onScreen && (page == nil || page == .heroic) }

    // iPadOS 27 draws MacShack on its side over the whole screen of an iPad held upright, but leaves it a small window's 10
    // points at the top. The status bar is 32 high there: the clock lay on Close and the battery on +. A small window reports
    // the same status bar with none over it, and its own size as the screen's: only its place tells them apart.
    private static func clearStatusBar() {
        guard let scene = ShackDeviceScene(), let window = scene.windows.first, let root = window.rootViewController else { return }
        let fills = window.convert(CGPoint.zero, to: scene.screen.coordinateSpace) == .zero
        root.additionalSafeAreaInsets.top = fills ? max(0, (scene.statusBarManager?.statusBarFrame.height ?? 0) - window.safeAreaInsets.top) : 0
    }

    // A dock icon, or a first-screen button. dockAction decides for both: Steam or Heroic opens when it is set up and
    // current, else its setup comes first; neither can start a second time before MacShack does.
    private func launch(_ which: DeskApp) {
        switch dockAction(which, launchState) {
        case .bigPicture: app.openBigPicture()
        case .steamSetup: setupMode = .open
        case .heroic: page = .heroic
        case .heroicSetup: page = .heroicSetup
        case .window(let w): desk.open(w)
        case .classic: shell.mode = .classic
        case .restart(let why): explain(why)
        }
    }

    private func explain(_ why: Restart) {
        switch why {
        case .steamEnded: app.error = Self.steamEnded
        case .steamSilent: app.openSteamAfresh()
        case .steamOpen: app.error = HeroicKit.steamOpen
        case .heroicOpen: app.error = HeroicKit.heroicOpen
        case .heroicOnce: app.error = HeroicKit.heroicOnce
        }
    }

    // A game pinned to the desktop.
    private func play(_ pin: DeskPin) {
        guard let steamApp = pin.app else {
            if let url = pin.url(desk.fileRoots) { app.launch(url) }
            return
        }
        if let why = pin.trouble(desk.fileRoots) { app.error = why; return }
        if app.launched, let place = pin.steamPlace(desk.fileRoots), !app.steamStarted.contains(place) {
            app.error = "Steam started without the games on this drive. Close MacShack and open it again, then start “\(pin.title)”."
            return
        }
        var s = launchState
        s.steamCurrent = SteamSetup.isReady
        switch pinAction(s) {
        case .play: app.playSilently(steamApp, title: pin.title)
        case .steamSetup: setupMode = .open
        case .restart(let why): explain(why)
        }
    }

    private var launchState: LaunchState {
        LaunchState(steamLaunched: app.launched, steamEnded: app.ended, steamCurrent: SteamSetup.isCurrent,
                    heroicInstalled: HeroicKit.installedDir != nil, heroicEverStarted: ShackHeroic.shared().everStarted,
                    steamSilent: app.silentSteam)
    }

    // Setup (first, update or repair) just finished: Big Picture, unless Steam or Heroic already ran in this process.
    // Then the dock's reason why it can't open (an update to Valve's latest isn't "current", so it isn't asked about).
    private func afterSetup() {
        if case .restart = dockAction(.steam, launchState) { launch(.steam) } else { app.openBigPicture() }
    }

    static let steamEnded = "Steam closed. Close and reopen MacShack to open Big Picture again."

    // A page asked for (onboarding, a link, a launch argument) as the desktop shows it: Local Games and Settings windows.
    private static func route(_ page: Page, desk: DesktopState) {
        switch page {
        case .games: desk.open(.games)
        case .settings: desk.open(.settings)
        case .windowsGames:
            desk.pane = .windows
            desk.open(.settings)
        case .heroic, .heroicSetup: break   // pages: the caller shows them
        }
    }

    // The menu bar's controller and battery. Battery level is -1 where it isn't known (the simulator).
    private static func menuStatus() -> MenuStatus {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return MenuStatus(controller: !GCController.controllers().isEmpty, battery: level < 0 ? nil : level)
    }
}
