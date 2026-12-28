import SwiftUI

// The folders on external drives that games run from. The player picks each in Settings, then MacShack Play opens and asks for the same folder, as iOS gives each app its own access
// (ShackDrive.h). Files shows them and pins their games; Local Games lists those and the ones added with +, or all of a folder
// whose switch is on.
struct DriveFolder: Identifiable, Equatable {
    let library: String     // ShackDrive's id
    var name: String
    var state: ShackDriveState
    var place: URL          // where it is, or was
    var seen = false        // looked for
    var isOpen = false      // it was there
    var id: String { library }
    var isAway: Bool { seen && !isOpen }
}

extension AppModel {
    // MARK: are they there?

    // Until cancelled. iOS tells no app when a drive comes or goes, so this looks every 3 s, off the main thread.
    func watchDrive() async {
        while !Task.isCancelled {
            await readDrives()
            try? await Task.sleep(for: .seconds(3))
        }
    }
    // The list, at once; then each folder is looked for by itself, and a slow one holds up no other.
    func readDrives() async {
        guard let group = WindowsSetup.group else { return }
        let found = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: ShackDrive.folders(inGroup: group).map { ($0.library, $0.name, $0.state, $0.path) }) }
        }
        let now = found.map { library, name, state, path in
            var one = drives.first { $0.library == library } ?? DriveFolder(library: library, name: name, state: state, place: URL(fileURLWithPath: path, isDirectory: true))
            (one.name, one.state) = (name, state)
            return one
        }
        // From when there was one folder, and one switch
        if !drivesRead, let first = now.first, UserDefaults.standard.object(forKey: "drive.scans") == nil, UserDefaults.standard.bool(forKey: "drive.scan") {
            driveScans = [first.library]
        }
        // Only what changed: every write redraws what shows it.
        if drives != now { drives = now }
        if !drivesRead { drivesRead = true }
        for one in now { look(for: one.library) }
    }
    private func look(for library: String) {
        guard looking.insert(library).inserted else { return }
        DispatchQueue.global(qos: .utility).async {
            let folder = Self.openDrive(library)
            Task { @MainActor in
                self.looking.remove(library)
                guard let i = self.drives.firstIndex(where: { $0.library == library }) else { return }
                var one = self.drives[i]
                (one.seen, one.isOpen, one.place) = (true, folder != nil, folder ?? one.place)
                if let folder, !self.drives[i].isOpen { self.takeOver(in: folder, library); self.findSteam(in: folder, library) }
                if one != self.drives[i] { self.drives[i] = one }
            }
        }
    }
    // An earlier build had one folder, and a folder around that one took its place: the games of the inner one are the outer's now,
    // so their pins and saves go on.
    private func takeOver(in folder: URL, _ library: String) {
        guard let group = WindowsSetup.group else { return }
        let listed = Set(drives.map(\.library))
        Task {
            let inner = await offMain { ShackDrive.libraries(in: folder) }.filter { !listed.contains($0.key) }
            guard !inner.isEmpty else { return }
            let moved = await Self.onDisk { inner.reduce(0) { $0 + ((try? LocalGames.move(from: $1.key, to: library, under: $1.value, group)) ?? 0) } }
            if moved > 0 { NSLog("[MacShack] external drive: %d games of a folder inside this one are its games now", moved); scanWindows() }
        }
    }
    var driveRoots: [FileRoots.Drive] { drives.map { .init(library: $0.library, name: $0.name, url: $0.place, away: $0.isAway, steam: steamFolders($0.library)) } }
    func steamFolders(_ library: String) -> Set<String> { Set(steamPlaces.filter { $0.hasPrefix(library + "/") }.map { String($0.dropFirst(library.count + 1)) }) }

    private func drive(of game: URL) -> WindowsGame.Drive? {    // a pin's URL is not always spelled as the list's
        (windowsGames[game] ?? windowsGames.first { $0.key.path == game.path }?.value)?.drive
    }
    // A game whose own folder is not there, or not in the list any more.
    func isAway(_ game: URL) -> Bool {
        guard drivesRead, let its = drive(of: game) else { return false }
        return drives.first { $0.library == its.library }?.isAway ?? true
    }
    // Said, and gone again once the drive is back.
    func driveMissing(for game: URL) -> Bool {
        guard isAway(game), let its = drive(of: game), let folder = drives.first(where: { $0.library == its.library }) else { return false }   // not in the list: drive(for:) says so
        say("The external drive with the folder “\(folder.name)” isn't plugged in. Plug it back in to play “\(displayName(game))”. If it is plugged in, unplug it first: iPadOS "
            + "closes a drive when a big game leaves too little memory. If that doesn't help, choose the folder again in Settings > External Drive.") { self.isAway(game) && self.error != nil }
        return true
    }

    // MARK: their setup

    // library: that folder again; nil: one more.
    func chooseDrive(_ folder: URL, again library: String?) {
        guard !busy, !mustStop(), let group = WindowsSetup.group else { return }
        driveStatus = ""
        preparing = true
        preparationStatus = "Setting up “\(folder.lastPathComponent)”…"
        Task {
            let result = await offMain { Result { try ShackDrive.chooseFolder(folder, library: library, group: group, play: false) } }
            idle()
            switch result {
            case .success(let its):
                if let i = drives.firstIndex(where: { $0.library == its }) { drives[i].place = folder }
                await readDrives()
                finishDrive(its)
            case .failure(let why): driveStatus = why.localizedDescription
            }
        }
    }

    // MacShack Play's half.
    func finishDrive(_ library: String) {
        guard !busy, !mustStop(), let folder = drives.first(where: { $0.library == library }) else { return }
        guard WindowsSetup.playInstalled else { driveStatus = ShackPlayMissing; return }
        driveStatus = "MacShack Play asks for “\(folder.name)”, too. Tap Open there."
        ShackPlayStart("drive", ["library": library, "folder": folder.place.path]) { status in
            Task { @MainActor in
                await self.readDrives()
                if self.drives.first(where: { $0.library == library })?.state == .ready {
                    self.driveStatus = "“\(folder.name)” is ready. It is in Files, under Locations. Hold a game there to pin it to the desktop, or add it with + in Local Games."
                    if self.driveScans.contains(library) { self.scanDrive(library) }
                } else if status == EAGAIN { self.driveStatus = "A game is still running in MacShack Play. Quit it, then tap Finish Setup." }
                else { self.driveStatus = "Not finished: MacShack Play needs the folder “\(folder.name)”, too. Tap Finish Setup." }
            }
        }
    }

    // Local Games' entries for games in it, also those that only wait to be dropped.
    private func games(in library: String) -> [URL] { windowsGames.filter { $0.value.drive?.library == library }.keys.sorted { $0.path < $1.path } }
    func whatGoes(with library: String) -> String {
        let names = games(in: library).filter { games.contains($0) }.map { "“\(displayName($0))”" }
        let some = names.prefix(6) + (names.count > 6 ? ["\(names.count - 6) more"] : [])
        return (names.isEmpty ? "None of its games are in Local Games or pinned." : "\(Array(some).formatted(.list(type: .and))) \(names.count == 1 ? "leaves Local Games, and its pin leaves" : "leave Local Games, and their pins leave") the desktop.")
            + " Nothing on the drive changes, and saves on this device stay: add the folder again to go on playing. Its small file “\(ShackDriveMarker)” stays there, too; without MacShack you can delete it."
    }
    // MacShack's access to the folder and its own entries. Neither the drive nor a save.
    func removeDrive(_ library: String) {
        guard !busy, !mustStop(), let group = WindowsSetup.group, let folder = drives.first(where: { $0.library == library }) else { return }
        do { try ShackDrive.removeLibrary(library, inGroup: group) } catch {
            driveStatus = "“\(folder.name)” could not be removed: \(error.localizedDescription)"
            return
        }
        let its = games(in: library)
        drives.removeAll { $0.library == library }
        driveScans.remove(library)
        steamFound[library] = nil
        steamPlaces = steamPlaces.filter { !$0.hasPrefix(library + "/") }
        steamWrites = steamWrites.filter { !$0.hasPrefix(library + "/") }
        for game in its { drop(game) }
        unpin(Set(its.map(\.path) + [DeskPin.onDrive(library)]))
        driveStatus = "“\(folder.name)” was removed. The folder and its games are still on the drive."
    }

    // MARK: Steam's libraries in them (ShackSteamDrive.h)

    private func findSteam(in folder: URL, _ library: String) {
        Task { steamFound[library] = await offMain { ShackSteamDriveFind(folder) } }
    }
    private static var noWindows: String? { ShackWindowsGamesOn() ? nil : "Windows games aren't set up (Settings > Windows games)" }
    private nonisolated static var steamRoot: String { NSHomeDirectory() + "/Library/Application Support/Steam" }

    // On: only what Steam would get is looked up and said. Steam has it from its next start.
    func useWithSteam(_ library: String, _ name: String, _ on: Bool) {
        let place = library + "/" + name, called = name.isEmpty ? "This library" : "“\(name)”"
        guard on, let group = WindowsSetup.group else {
            steamPlaces.remove(place)
            steamWrites.remove(place)
            driveStatus = "\(called) leaves Steam at its next start. Nothing on the drive changes."
            return
        }
        guard !busy else { return }
        let noWindows = Self.noWindows, writes = steamWrites.contains(place)
        preparing = true
        preparationStatus = "Looking at Steam's games on the drive…"
        Task {
            let games: [(name: String, left: String?)]? = await offMain {
                guard let folder = Self.openDrive(library) else { return nil }
                return ShackSteamDriveLook(name.isEmpty ? folder : folder.appendingPathComponent(name, isDirectory: true), ShackSteamDriveInstalled(Self.steamRoot, group), noWindows, writes ? [] : nil).map { ($0.name, $0.left) }
            }
            idle()
            guard let games else { driveStatus = "The external drive doesn't answer. Plug it in, then try again."; return }
            steamPlaces.insert(place)
            let ready = games.filter { $0.left == nil }.map { "“\($0.name)”" }, left = games.filter { $0.left != nil }
            driveStatus = ([ready.isEmpty ? "No game in \(called) can be played from here yet." : "Steam has \(ready.formatted(.list(type: .and))) from its next start."]
                + (left.isEmpty ? [] : ["Left out:"]) + left.map { "“\($0.name)”: \($0.left!)" }).joined(separator: "\n")
        }
    }

    func letSteamWrite(_ library: String, _ name: String, _ on: Bool) {
        let place = library + "/" + name
        if on { steamWrites.insert(place) } else { steamWrites.remove(place) }
        useWithSteam(library, name, true)     // what that changes for its games
    }

    // Before Steam starts, while "Starting Steam…" shows: a moment for that screen, then the libraries, 30 s at most.
    func connectSteamDrives(then start: @escaping () -> Void) {
        steamStarted = steamPlaces.filter { place in !drives.contains { $0.isAway && place.hasPrefix($0.library + "/") } }
        let places = steamPlaces.sorted(), writes = steamWrites, noWindows = Self.noWindows
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !places.isEmpty, let group = WindowsSetup.group else { return start() }
            let backup = URL.libraryDirectory.appending(path: "Steam Drive Backup", directoryHint: .isDirectory), logs = Self.documents.appending(path: "Logs", directoryHint: .isDirectory)
            let left = await offMain {
                try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                return ShackSteamDrivePrepare(places, writes, group, Self.steamRoot, backup, logs.appending(path: "steam-drive.txt"), noWindows, 30)
            }
            start()
            if !left.isEmpty {
                try? await Task.sleep(for: .seconds(2))     // once the island overlay is up to say it
                NotificationCenter.default.post(name: Notification.Name("ShackGameNotStarted"), object: "Steam runs without the games on the external drive. " + left.joined(separator: "\n"))
            }
            for wait in [60, 540] {     // what Steam made of them, for the log
                try? await Task.sleep(for: .seconds(wait))
                _ = await offMain { ShackSteamDriveReport() }
            }
        }
    }

    // MARK: their games

    private nonisolated static func games(on folder: URL, _ group: URL, _ library: String, engine: URL?, macs: URL) -> LocalGames.Drive {
        .init(folder: folder, library: library, engine: engine, group: group, games: macs) { app in
            let intel = ShackInstaller.translation(forAppPath: app) != nil
            return (intel || ShackInstaller.requiresJIT(atAppPath: app), intel)
        }
    }
    private func onDrive<T: Sendable>(_ library: String, _ status: String, _ work: @escaping @Sendable (LocalGames.Drive) throws -> T, done: @escaping (Result<T, Error>) -> Void) {
        guard !busy, let group = WindowsSetup.group else { return }
        let engine = ShackWindowsGamesSetUp() ? group.appendingPathComponent("Windows/engine") : nil, macs = Self.documents.appendingPathComponent("Games")
        preparing = true
        preparationStatus = status
        Task {
            let result: Result<T, Error>
            switch await offMain({ Result { try ShackDrive.openLibrary(library, inGroup: group, play: false) } }) {   // not on the disk's queue, as it may take a while
            case .success(let folder): result = await Self.onDisk { Result { try work(Self.games(on: folder, group, library, engine: engine, macs: macs)) } }
            case .failure(let why): result = .failure(why)
            }
            idle()
            done(result)
        }
    }

    // That folder, if it is there. Blocks.
    nonisolated static func openDrive(_ library: String) -> URL? { WindowsSetup.group.flatMap { try? ShackDrive.openLibrary(library, inGroup: $0, play: false) } }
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

    // Files' Pin Game to Desktop, and + (keep): a small record on this device, for the pin or the tile. path: in that folder.
    func addFromDrive(_ path: String, in library: String, keep: Bool = false, done: @escaping (URL) -> Void) {
        error = nil
        onDrive(library, "Reading “\((path as NSString).lastPathComponent)”…", { try LocalGames.add(path, on: $0, keep: keep) }) { result in
            switch result {
            case .success(let game): done(game)
            case .failure(let why): self.error = why.localizedDescription
            }
        }
    }

    func scanDrive(_ library: String) {
        let name = drives.first { $0.library == library }?.name ?? ""
        driveStatus = ""
        onDrive(library, "Looking for games in “\(name)”…", { try LocalGames.addAll(on: $0) }) { result in
            self.scan()
            switch result {
            case .success(let (added, left)):
                let names = added.map { "“\($0)”" }.formatted(.list(type: .and))
                self.driveStatus = ([added.isEmpty ? "No new games found in “\(name)”." : "Added \(names) to Local Games."]
                    + left.prefix(5) + (left.count > 5 ? ["And \(left.count - 5) more that can't be added."] : [])).joined(separator: "\n")
            case .failure(let why): self.driveStatus = why.localizedDescription + " Plug in the drive with “\(name)”, then scan again."
            }
        }
    }
    func scanDrive(_ library: String, _ on: Bool) {
        if on { driveScans.insert(library) } else { driveScans.remove(library) }
        if on { scanDrive(library) } else { driveStatus = ""; dropUnlisted(); scanWindows() }
    }

    func pinsAre(_ now: Set<String>) {
        let fewer = !pinned.isSubset(of: now)
        pinned = now
        if fewer { dropUnlisted() }
        scanWindows()
    }
    // Neither pinned, nor added with +, nor scanned for: a game on a drive leaves nothing here but its saves.
    private func dropUnlisted() {
        guard drivesRead, !busy, !ShackPlayBusy() else { return }
        for (game, record) in windowsGames where !isListed(game, record) { drop(game) }
    }
    private func drop(_ game: URL) {
        if game.pathExtension == "app" { delete(game); windowsGames[game] = nil } else { delete(game, saves: false) }
    }
}

// What the desktop shows of them (DesktopState).
struct DriveSight: Equatable {
    var drives: [FileRoots.Drive], games: [String: String], awayGames: Set<String>
    @MainActor init(_ app: AppModel) {
        func path(_ game: URL) -> String { "LocalGames/" + game.lastPathComponent }     // a pin's, in the App Group
        drives = app.driveRoots
        games = Dictionary(app.windowsGames.compactMap { game, record in
            LocalGames.place(record).map { (record.drive!.library + "/" + $0, path(game)) }
        }, uniquingKeysWith: { a, _ in a })
        awayGames = Set(app.windowsGames.keys.filter(app.isAway).map(path))
    }
}

struct ExternalDriveSection: View {
    @Environment(AppModel.self) private var app
    @State private var explaining = false
    @State private var choosing = false
    @State private var again: String?       // that folder is chosen again; nil: one more
    @State private var removing: DriveFolder?

    var body: some View {
        Section {
            ForEach(app.drives) { row($0) }
            Button("Add Folder…") { explaining = true }
                .disabled(app.busy)
                .alert("Games on an external drive", isPresented: $explaining) {
                    Button("Choose Folder") { again = nil; choosing = true }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Choose a folder that holds games. MacShack adds one small file to it, “\(ShackDriveMarker)”, to know the folder again. Then MacShack Play opens and asks for the same folder.")
                }
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { picked in
                    switch picked {
                    case .success(let folder): app.chooseDrive(folder, again: again)
                    case .failure(let why): app.driveStatus = why.localizedDescription
                    }
                }
            if app.preparing { ProgressView { Text(app.preparationStatus) } }
            else if !app.driveStatus.isEmpty { Text(app.driveStatus).font(.footnote).textSelection(.enabled) }
        } header: { Text("External Drive") } footer: {
            Text("Games in these folders run from the drive and are not copied to this device. Pin them from Files on the desktop, or add them with + in Local Games. With a folder's scan on, Local Games lists all of its games, also from subfolders. MacShack never moves, changes or deletes them, unless you let Steam update its own; a game may save beside itself, as on a computer. Keep the drive plugged in while one runs.")
        }
        .task { await app.readDrives() }
        .alert("Remove “\(removing?.name ?? "")”?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { folder in
            Button("Remove", role: .destructive) { app.removeDrive(folder.library) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(app.whatGoes(with: $0.library)) }
    }

    // Found there now, or switched on before
    private func steam(in folder: DriveFolder) -> [String] {
        let on = app.steamFolders(folder.library)
        return Set(on + (app.steamFound[folder.library] ?? [])).sorted()
    }
    @ViewBuilder private func row(_ folder: DriveFolder) -> some View {
        let scans = app.driveScans.contains(folder.library)
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                    Text(folder.isAway ? "Not plugged in" : folder.state == .half ? "Setup not finished" : folder.seen ? "Ready" : "Looking for it…").font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: folder.isAway ? "externaldrive.badge.exclamationmark" : "externaldrive").foregroundStyle(folder.isAway ? Color.yellow : .secondary)
            }
            Spacer()
            Menu {
                if scans { Button("Scan Again", systemImage: "arrow.clockwise") { app.scanDrive(folder.library) }.disabled(!folder.isOpen || folder.state != .ready) }
                Button("Choose Again…", systemImage: "folder") { again = folder.library; choosing = true }
                Button("Remove…", systemImage: "trash", role: .destructive) { removing = folder }
            } label: { Image(systemName: "ellipsis.circle").imageScale(.large).accessibilityLabel("\(folder.name): more") }
                .disabled(app.busy)
        }
        if folder.state == .half { Button("Finish Setup") { app.finishDrive(folder.library) }.disabled(app.busy) }
        if folder.state == .ready {
            Toggle("Scan “\(folder.name)” for games", isOn: Binding { scans } set: { app.scanDrive(folder.library, $0) }).disabled(app.busy)
            ForEach(steam(in: folder), id: \.self) { name in
                let place = folder.library + "/" + name, writes = app.steamWrites.contains(place)
                Toggle(isOn: Binding { app.steamPlaces.contains(folder.library + "/" + name) } set: { app.useWithSteam(folder.library, name, $0) }) {
                    Text("Use “\(name.isEmpty ? folder.name : name)” with Steam")
                    Text("Steam in MacShack plays its games from the drive." + (writes ? "" : " It can't change them."))
                }
                .disabled(app.busy)
                if app.steamPlaces.contains(place) {
                    Toggle(isOn: Binding { writes } set: { app.letSteamWrite(folder.library, name, $0) }) {
                        Text("Updates and new games")
                        Text("Steam in MacShack may update these games, install new ones to “External drive” and uninstall them. Your computer's Steam sees the changes. Keep the drive plugged in meanwhile.")
                    }
                    .disabled(app.busy)
                }
            }
        }
    }
}
