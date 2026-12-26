import SwiftUI

// One folder on an external drive that games run from. The
// player picks it in Settings, then MacShack Play opens and asks for the same folder, as iOS gives each app its own access
// (ShackDrive.h). Files shows it and pins its games; Local Games lists those and the ones added with +, or all with the switch on.
extension AppModel {
    // MARK: is it there?

    // Until cancelled. iOS tells no app when a drive comes or goes, so this looks every 3 s, off the main thread.
    func watchDrive() async {
        while !Task.isCancelled {
            await lookForDrive()
            try? await Task.sleep(for: .seconds(3))
        }
    }
    func lookForDrive() async {
        guard let group = WindowsSetup.group else { return }
        let (state, library, path, folder) = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let state = ShackDrive.state(inGroup: group)
                done.resume(returning: (state, ShackDrive.library(inGroup: group), ShackDrive.path(inGroup: group),
                                        state == .none ? nil : try? ShackDrive.open(inGroup: group, play: false)))
            }
        }
        // Only what changed: every write redraws what shows it.
        if driveState != state { driveState = state }
        if driveLibrary != library { driveLibrary = library }
        let place = folder ?? (drivePath ?? path.map { URL(fileURLWithPath: $0, isDirectory: true) })
        if drivePath != (state == .none ? nil : place) { drivePath = state == .none ? nil : place }
        if driveURL != folder { driveURL = folder }
        if !driveSeen { driveSeen = true }
    }

    // A game whose drive is not plugged in, or that is in another folder than the one chosen now. A pin's URL is not always
    // spelled as the list's.
    func isAway(_ game: URL) -> Bool {
        guard driveSeen, let its = (windowsGames[game] ?? windowsGames.first { $0.key.path == game.path }?.value)?.drive else { return false }
        return driveURL == nil || its.library != driveLibrary
    }
    // Said, and gone again once the drive is back.
    func driveMissing(for game: URL) -> Bool {
        guard isAway(game), driveURL == nil else { return false }      // another folder: drive(for:) says so
        say("The external drive isn't plugged in. Plug it back in to play “\(displayName(game))”. If it is plugged in, choose its folder again in "
            + "Settings > External Drive.") { self.driveURL == nil && self.error != nil }
        return true
    }

    // MARK: its setup

    func chooseDrive(_ folder: URL) {
        guard !busy, !mustStop(), let group = WindowsSetup.group else { return }
        driveStatus = ""
        preparing = true
        preparationStatus = "Setting up the external drive…"
        Task {
            let result = await Self.onDisk { Result { try ShackDrive.chooseFolder(folder, group: group, play: false) } }
            idle()
            drivePath = nil
            await lookForDrive()
            if case .failure(let why) = result { driveStatus = why.localizedDescription } else { finishDrive() }
        }
    }

    // MacShack Play's half.
    func finishDrive() {
        guard !busy, !mustStop(), let group = WindowsSetup.group else { return }
        guard WindowsSetup.playInstalled else { driveStatus = ShackPlayMissing; return }
        driveStatus = "MacShack Play asks for the same folder. Tap Open there."
        ShackPlayStart("drive", ["folder": ShackDrive.path(inGroup: group) ?? ""]) { status in
            Task { @MainActor in
                await self.lookForDrive()
                if self.driveState == .ready {
                    self.driveStatus = "Ready. The folder is in Files, under Locations. Hold a game there to pin it to the desktop, or add it with + in Local Games."
                    if self.scansDrive { self.scanDrive() }
                } else if status == EAGAIN { self.driveStatus = "A game is still running in MacShack Play. Quit it, then tap Finish Setup." }
                else { self.driveStatus = "Not finished: MacShack Play needs the same folder. Tap Finish Setup." }
            }
        }
    }

    // MARK: its games

    private nonisolated static func games(on folder: URL, _ group: URL, _ library: String, engine: URL?, macs: URL) -> LocalGames.Drive {
        .init(folder: folder, library: library, engine: engine, group: group, games: macs) { app in
            let intel = ShackInstaller.translation(forAppPath: app) != nil
            return (intel || ShackInstaller.requiresJIT(atAppPath: app), intel)
        }
    }
    private func onDrive<T: Sendable>(_ status: String, _ work: @escaping @Sendable (LocalGames.Drive) throws -> T, done: @escaping (Result<T, Error>) -> Void) {
        guard !busy, let group = WindowsSetup.group, let library = driveLibrary ?? ShackDrive.library(inGroup: group) else { return }
        let engine = ShackWindowsGamesSetUp() ? group.appendingPathComponent("Windows/engine") : nil, macs = Self.documents.appendingPathComponent("Games")
        preparing = true
        preparationStatus = status
        Task {
            let result = await Self.onDisk { Result { try work(Self.games(on: ShackDrive.open(inGroup: group, play: false), group, library, engine: engine, macs: macs)) } }
            idle()
            done(result)
        }
    }

    // The chosen folder, if it is there. Blocks.
    nonisolated static func openDrive() -> URL? { WindowsSetup.group.flatMap { try? ShackDrive.open(inGroup: $0, play: false) } }
    // On another volume than MacShack's own files.
    nonisolated static func isExternal(_ url: URL) -> Bool {
        func volume(_ path: String) -> String? {
            var info = statfs()
            guard statfs(path, &info) == 0 else { return nil }
            return withUnsafeBytes(of: info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        guard let its = volume(url.path), let own = volume(NSHomeDirectory()) else { return false }
        return its != own
    }

    // Files' Pin Game to Desktop, and + (keep): a small record on this device, for the pin or the tile.
    func addFromDrive(_ path: String, keep: Bool = false, done: @escaping (URL) -> Void) {
        error = nil
        onDrive("Reading “\((path as NSString).lastPathComponent)”…", { try LocalGames.add(path, on: $0, keep: keep) }) { result in
            switch result {
            case .success(let game): done(game)
            case .failure(let why): self.error = why.localizedDescription
            }
        }
    }

    func scanDrive() {
        driveStatus = ""
        onDrive("Looking for games on the external drive…", { try LocalGames.addAll(on: $0) }) { result in
            self.scan()
            switch result {
            case .success(let (added, left)):
                let names = added.map { "“\($0)”" }.formatted(.list(type: .and))
                self.driveStatus = ([added.isEmpty ? "No new games found." : "Added \(names) to Local Games."]
                    + left.prefix(5) + (left.count > 5 ? ["And \(left.count - 5) more that can't be added."] : [])).joined(separator: "\n")
            case .failure(let why): self.driveStatus = why.localizedDescription + " Plug it in, then scan again."
            }
        }
    }
    func scanDrive(_ on: Bool) {
        scansDrive = on
        if on { scanDrive() } else { driveStatus = ""; dropUnlisted(); scanWindows() }
    }

    func pinsAre(_ now: Set<String>) {
        let fewer = !pinned.isSubset(of: now)
        pinned = now
        if fewer { dropUnlisted() }
        scanWindows()
    }
    // Neither pinned, nor added with +, nor scanned for: a game on the drive leaves nothing here but its saves.
    private func dropUnlisted() {
        guard !scansDrive, !busy, !ShackPlayBusy() else { return }
        for (game, record) in windowsGames where !isListed(game, record) {
            if game.pathExtension == "app" { delete(game) } else { delete(game, saves: false) }
        }
    }
}

// What the desktop shows of it (DesktopState).
struct DriveSight: Equatable {
    var folder: URL?, away: Bool, games: [String: String], awayGames: Set<String>
    @MainActor init(_ app: AppModel) {
        func path(_ game: URL) -> String { "LocalGames/" + game.lastPathComponent }     // a pin's, in the App Group
        let its = app.windowsGames.filter { $0.value.drive != nil }
        folder = app.drivePath
        away = app.driveSeen && app.driveURL == nil
        games = Dictionary(its.filter { $0.value.drive?.library == app.driveLibrary }.compactMap { game, record in
            LocalGames.place(record).map { ($0, path(game)) }
        }, uniquingKeysWith: { a, _ in a })
        awayGames = Set(its.keys.filter(app.isAway).map(path))
    }
}

struct ExternalDriveSection: View {
    @Environment(AppModel.self) private var app
    @State private var explaining = false
    @State private var choosing = false

    var body: some View {
        Section {
            if app.driveState != .none, let folder = app.drivePath {
                LabeledContent("Folder") {
                    if app.driveSeen && app.driveURL == nil {
                        Label("\(folder.lastPathComponent), not plugged in", systemImage: "externaldrive.badge.exclamationmark").foregroundStyle(.yellow)
                    } else { Text(folder.lastPathComponent) }
                }
            }
            if app.driveState == .half { Button("Finish Setup") { app.finishDrive() }.disabled(app.busy) }
            Button(app.driveState == .none ? "Choose Folder…" : "Choose Folder Again…") { explaining = true }
                .disabled(app.busy)
                .alert("Games on an external drive", isPresented: $explaining) {
                    Button("Choose Folder") { choosing = true }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Choose the folder that holds your games. MacShack adds one small file to it, “\(ShackDriveMarker)”, to know the folder again. Then MacShack Play opens and asks for the same folder.")
                }
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { picked in
                    switch picked {
                    case .success(let folder): app.chooseDrive(folder)
                    case .failure(let why): app.driveStatus = why.localizedDescription
                    }
                }
            if app.driveState == .ready {
                Toggle("Scan this folder for games", isOn: Binding { app.scansDrive } set: { app.scanDrive($0) }).disabled(app.busy)
                if app.scansDrive { Button("Scan Again") { app.scanDrive() }.disabled(app.busy || app.driveURL == nil) }
            }
            if app.preparing { ProgressView { Text(app.preparationStatus) } }
            else if !app.driveStatus.isEmpty { Text(app.driveStatus).font(.footnote).textSelection(.enabled) }
        } header: { Text("External Drive") } footer: {
            Text("Games in this folder run from the drive and are not copied to this device. Pin them from Files on the desktop, or add them with + in Local Games. With the scan on, Local Games lists all of them, also from subfolders. MacShack never moves, changes or deletes them; a game may save beside itself, as on a computer. Keep the drive plugged in while one runs.")
        }
        .task { await app.lookForDrive() }
    }
}
