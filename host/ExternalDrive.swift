import SwiftUI

// Settings > External Drive: one folder on an external drive whose games Local Games lists and runs from there. The player picks
// it here, then MacShack Play opens and asks for the same folder, as iOS gives each app its own access (ShackDrive.h).
extension AppModel {
    func readDrive() { driveState = WindowsSetup.group.map { ShackDrive.state(inGroup: $0) } ?? .none }

    func chooseDrive(_ folder: URL) {
        guard !busy, !mustStop(), let group = WindowsSetup.group else { return }
        driveStatus = ""
        preparing = true
        preparationStatus = "Setting up the external drive…"
        Task {
            let result = await Self.onDisk { Result { try ShackDrive.chooseFolder(folder, group: group, play: false) } }
            idle()
            readDrive()
            if case .failure(let why) = result { driveStatus = why.localizedDescription } else { finishDrive() }
        }
    }

    // MacShack Play's half, then the games.
    func finishDrive() {
        guard !busy, !mustStop(), let group = WindowsSetup.group else { return }
        guard WindowsSetup.playInstalled else { driveStatus = ShackPlayMissing; return }
        driveStatus = "MacShack Play asks for the same folder. Tap Open there."
        ShackPlayStart("drive", ["folder": ShackDrive.path(inGroup: group) ?? ""]) { status in
            DispatchQueue.main.async {
                self.readDrive()
                if self.driveState == .ready { self.addDriveGames() }
                else if status == EAGAIN { self.driveStatus = "A game is still running in MacShack Play. Quit it, then tap Finish Setup." }
                else { self.driveStatus = "Not finished: MacShack Play needs the same folder. Tap Finish Setup." }
            }
        }
    }

    func addDriveGames() {
        guard !busy, let group = WindowsSetup.group, let library = ShackDrive.library(inGroup: group) else { return }
        let engine = ShackWindowsGamesSetUp() ? group.appendingPathComponent("Windows/engine") : nil, games = Self.documents.appendingPathComponent("Games")
        driveStatus = ""
        preparing = true
        preparationStatus = "Looking for games on the external drive…"
        Task {
            let result = await Self.onDisk { Result {
                let drive = try ShackDrive.open(inGroup: group, play: false)
                return try LocalGames.addNew(from: drive, library: library, engine: engine, group: group, games: games) { app in
                    let intel = ShackInstaller.translation(forAppPath: app) != nil
                    return (intel || ShackInstaller.requiresJIT(atAppPath: app), intel)
                }
            } }
            idle()
            scan()
            switch result {
            case .success(let (added, left)):
                let names = added.map { "“\($0)”" }.formatted(.list(type: .and))
                driveStatus = ([added.isEmpty ? "No new games found." : "Added \(names) to Local Games."]
                    + left.prefix(5) + (left.count > 5 ? ["And \(left.count - 5) more folders without a game that can be added."] : [])).joined(separator: "\n")
            case .failure(let why): driveStatus = why.localizedDescription + " Plug it in, then try again. If it is plugged in, choose the folder again."
            }
        }
    }
}

struct ExternalDriveSection: View {
    @Environment(AppModel.self) private var app
    @State private var explaining = false
    @State private var choosing = false

    var body: some View {
        Section {
            if app.driveState != .none, let path = WindowsSetup.group.flatMap({ ShackDrive.path(inGroup: $0) }) {
                LabeledContent("Folder", value: (path as NSString).lastPathComponent)
            }
            if app.driveState == .half { Button("Finish Setup") { app.finishDrive() }.disabled(app.busy) }
            if app.driveState == .ready { Button("Look for New Games") { app.addDriveGames() }.disabled(app.busy) }
            Button(app.driveState == .none ? "Choose Folder…" : "Choose Folder Again…") { explaining = true }
                .disabled(app.busy)
                .alert("Games on an external drive", isPresented: $explaining) {
                    Button("Choose Folder") { choosing = true }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Choose the folder that holds your games, each in its own folder. MacShack adds one small file to it, “\(ShackDriveMarker)”, to know the folder again. Then MacShack Play opens and asks for the same folder.")
                }
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { picked in
                    switch picked {
                    case .success(let folder): app.chooseDrive(folder)
                    case .failure(let why): app.driveStatus = why.localizedDescription
                    }
                }
            if app.preparing { ProgressView { Text(app.preparationStatus) } }
            else if !app.driveStatus.isEmpty { Text(app.driveStatus).font(.footnote).textSelection(.enabled) }
        } header: { Text("External Drive") } footer: {
            Text("Mac and Windows games in this folder run from the drive and are not copied to this device. MacShack never moves, changes or deletes them; a game may save beside itself, as on a computer. Keep the drive plugged in while one runs.")
        }
        .onAppear { app.readDrive() }
    }
}
