import Foundation

// Heroic Games Launcher's pieces (README, "Heroic Games Launcher"; heroic-kit/README.md): MacShack's Heroic kit (GPL-3.0,
// heroic-kit/build.sh's zip, a release of this repository) and nodejs.org's Node, each pinned by sha256. They are
// downloaded, checked and unpacked into Library/Application Support/MacShack/HeroicKit, and Node is prepared and signed
// (ShackNodePrepare). Nothing of either is built into MacShack. Log: Documents/Logs/heroic-setup.log.
enum HeroicKit {
    // heroic-kit/VERSIONS' KIT_VERSION. The sha256 is that of the zip build.sh makes from the committed heroic-kit/.
    static let kitVersion = 1
    static let kit = WindowsKit.Download(name: "MacShack Heroic kit \(kitVersion)",
                                         url: URL(string: "https://github.com/Jfishin/MacShack/releases/download/heroic-kit-\(kitVersion)/heroic-kit-\(kitVersion).zip")!,
                                         sha256: "f484818449cdc9eabbc3753d4e7a68f74beca2ee1d43bc1a3f21320a670536d6")
    // As prep/node/fetch_node.sh pins it (and heroic-kit/VERSIONS repeats it).
    static let nodeVersion = "22.24.0"
    static let node = WindowsKit.Download(name: "Node.js \(nodeVersion)",
                                          url: URL(string: "https://nodejs.org/dist/v\(nodeVersion)/node-v\(nodeVersion)-darwin-arm64.tar.gz")!,
                                          sha256: "3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b")
    static let nodeEntry = "node-v\(nodeVersion)-darwin-arm64/bin/node"   // the one file of Node's archive MacShack keeps

    // Who made each piece: shown before anything downloads (HeroicSetupView).
    static let credits = [
        WindowsKit.Credit(piece: "Heroic Games Launcher", maker: "The Heroic Games Launcher team and contributors", license: "GPL-3.0",
                          link: URL(string: "https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher")!),
        WindowsKit.Credit(piece: "GOG downloads (heroic-gogdl)", maker: "The Heroic Games Launcher team and contributors", license: "GPL-3.0",
                          link: URL(string: "https://github.com/Heroic-Games-Launcher/heroic-gogdl")!),
        WindowsKit.Credit(piece: "gogdl's Python libraries (requests, urllib3, idna, charset-normalizer, certifi)",
                          maker: "Their authors", license: "Apache-2.0, MIT, BSD-3-Clause, MPL-2.0",
                          link: URL(string: "https://github.com/psf/requests")!),
        WindowsKit.Credit(piece: "Amazon downloads (nile)", maker: "imLinguin and contributors", license: "GPL-3.0",
                          link: URL(string: "https://github.com/imLinguin/nile")!),
        WindowsKit.Credit(piece: "nile's Python libraries (protobuf, json5, platformdirs)", maker: "Their authors",
                          license: "BSD-3-Clause, Apache-2.0, MIT", link: URL(string: "https://github.com/protocolbuffers/protobuf")!),
        WindowsKit.Credit(piece: "Epic downloads (legendary)", maker: "legendary's authors and contributors", license: "GPL-3.0-or-later",
                          link: URL(string: "https://github.com/legendary-gl/legendary")!),
        WindowsKit.Credit(piece: "legendary's Python library (filelock)", maker: "Its authors", license: "MIT",
                          link: URL(string: "https://github.com/tox-dev/filelock")!),
        WindowsKit.Credit(piece: "Node.js, which runs Heroic", maker: "The OpenJS Foundation and Node.js contributors, downloaded from nodejs.org",
                          license: "MIT", link: URL(string: "https://nodejs.org")!),
        WindowsKit.Credit(piece: "Kit build and helpers", maker: "MacShack", license: "GPL-3.0-or-later (heroic-kit/)",
                          link: URL(string: "https://github.com/Jfishin/MacShack/tree/main/heroic-kit")!),
    ]

    // Plain words for the start refusals (ShackHeroic.m, ShackLoader.m, ShackNode.m): Node and the Steam client each stay
    // loaded once started, for the life of the process, so only a restart of MacShack opens the other, or Heroic again.
    static let steamOpen = "Steam is open. Restart MacShack to open Heroic Games Launcher."
    static let heroicOpen = "Heroic Games Launcher was opened. Restart MacShack to open Steam."
    static let heroicOnce = "Heroic Games Launcher can open once per MacShack start. Restart MacShack to open it again."
    static let cancelled = "You cancelled. Restart MacShack to open Heroic Games Launcher."
    static func plainWords(_ message: String) -> String {
        switch message {
        case "Quit Steam first": steamOpen
        case "Quit Heroic first": heroicOpen
        case "Heroic is already running.", "Heroic already ran; MacShack must restart to run it again.",
             "Node already ran in this process; MacShack must restart to run it again.": heroicOnce
        default: message
        }
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacShack/HeroicKit")
    }
    static var kitDir: URL { root.appendingPathComponent("\(kitVersion)") }
    static var nodeBinary: URL { root.appendingPathComponent("node-\(nodeVersion)/node") }
    private static var stampFile: URL { root.appendingPathComponent("setup.json") }
    private static var stamp: [String: String] { [kit.file: kit.sha256, node.file: node.sha256] }
    private static let cache = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/HeroicSetup")
    // A kit put in Documents by hand (Files, or devicectl) is used instead of the download when it matches the pin.
    static var localZip: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(kit.file) }

    /// The unpacked kit (the page at its root, backend/main.js), when this MacShack's pins are set up; Node beside it is
    /// nodeBinary.
    static var installedDir: URL? {
        guard let data = try? Data(contentsOf: stampFile), (try? JSONDecoder().decode([String: String].self, from: data)) == stamp,
              FileManager.default.fileExists(atPath: kitDir.appendingPathComponent("backend/main.js").path),
              FileManager.default.fileExists(atPath: nodeBinary.path) else { return nil }
        return kitDir
    }

    /// Downloads (or takes Documents' copy of the kit), checks, unpacks, prepares Node, and writes the stamp last.
    /// progress gets a short line for the screen (and the log) at each step.
    static func install(progress: @escaping @MainActor (String) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        func say(_ line: String) async { await MainActor.run { log(line); progress(line) } }
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        guard free >= 500_000_000 else {
            throw WindowsKit.Failure(String(format: "Setting up Heroic Games Launcher needs 500 MB free; this device has %.1f GB.", Double(free) / 1e9))
        }
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        // The kit: Documents' copy if there is one (it must match the pin), else the release.
        var kitZip = localZip
        if fm.fileExists(atPath: kitZip.path) {
            await say("Checking Documents/\(kit.file)")
            guard await offMain({ SteamClientManifest.sha256(of: kitZip) }) == kit.sha256 else {
                throw WindowsKit.Failure("Documents/\(kit.file) is not the kit this MacShack expects (its sha256 differs). Delete it to download the right one.")
            }
        } else {
            kitZip = try await fetch(kit, say: say, progress: progress)
        }
        let nodeTar = try await fetch(node, say: say, progress: progress)
        try Task.checkCancellation()
        await say("Unpacking")
        try? fm.removeItem(at: stampFile)
        let newKit = root.appendingPathComponent("\(kitVersion).new"), nodeDir = nodeBinary.deletingLastPathComponent()
        do {
            try await offMainThrowing {
                try? fm.removeItem(at: newKit)
                try fm.createDirectory(at: newKit, withIntermediateDirectories: true)
                if let failure = ShackSteamUnzip(kitZip.path, newKit.path) { throw WindowsKit.Failure("\(kit.name): \(failure)") }
                guard fm.fileExists(atPath: newKit.appendingPathComponent("backend/main.js").path) else {
                    throw WindowsKit.Failure("\(kit.name) has no backend/main.js")
                }
                try? fm.removeItem(at: kitDir)
                try fm.moveItem(at: newKit, to: kitDir)
                try? fm.removeItem(at: nodeDir)
                if let failure = ShackUnpackTarGzFile(nodeTar.path, nodeEntry, nodeDir.path) { throw WindowsKit.Failure("\(node.name): \(failure)") }
            }
        } catch {
            await offMain { try? FileManager.default.removeItem(at: newKit) }
            throw error
        }
        // Signed now, so the first start is quick; Heroic's start prepares it again only if MacShack or the profile changed.
        await say("Signing Node.js")
        try await offMainThrowing {
            var error: NSError?
            if ShackNodePrepare(nodeBinary.path, &error) == nil {
                throw WindowsKit.Failure("Node.js could not be signed: \(error?.localizedDescription ?? "unknown error")")
            }
        }
        try JSONEncoder().encode(stamp).write(to: stampFile)
        // What an older kit or Node left, and the downloads, go.
        await offMain {
            let keep: Set = [kitDir.lastPathComponent, nodeDir.lastPathComponent, stampFile.lastPathComponent]
            for item in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !keep.contains(item) {
                try? fm.removeItem(at: root.appendingPathComponent(item))
            }
            try? fm.removeItem(at: cache)
        }
        await say("Set up: kit \(kitVersion), Node.js \(nodeVersion)")
    }

    // A download into the cache: kept when a verified copy is there, else downloaded and checked (sha256), one retry.
    private static func fetch(_ piece: WindowsKit.Download, say: (String) async -> Void,
                              progress: @escaping @MainActor (String) -> Void) async throws -> URL {
        let file = cache.appendingPathComponent(piece.file)
        for attempt in 0..<2 {
            if await offMain({ SteamClientManifest.sha256(of: file) }) == piece.sha256 { return file }
            try Task.checkCancellation()
            await say("Downloading \(piece.name)\(attempt > 0 ? " again" : "")")
            let status = try await download(piece.url, to: file) { bytes in
                Task { @MainActor in progress("Downloading \(piece.name): \(bytes / 1_000_000) MB") }
            }
            if status == 404 { throw WindowsKit.Failure("\(piece.name) is not available at \(piece.url.host ?? "its source") (HTTP 404).") }
            guard status == 200 else { throw WindowsKit.Failure("\(piece.name): HTTP \(status). Check the connection and try again.") }
        }
        if await offMain({ SteamClientManifest.sha256(of: file) }) == piece.sha256 { return file }
        try? FileManager.default.removeItem(at: file)
        throw WindowsKit.Failure("\(piece.name) arrived damaged twice (sha256). Try again.")
    }

    @MainActor private static func log(_ line: String) { appendLog(line, tag: "HeroicSetup", file: "heroic-setup.log") }
}
