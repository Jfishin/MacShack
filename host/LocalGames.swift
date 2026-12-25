import Foundation

// Local Games on disk, without the screens. A Windows game added with + is a folder of its own in the App Group, where
// MacShack Play reads it:
//   LocalGames/<Name>/Game/       the files as picked
//   LocalGames/<Name>/pfx/        its C: drive (Play makes it at the first start): saves
//   LocalGames/<Name>/Kept/       after Delete, what the game had written beside its program
//   LocalGames/<Name>/game.json   written last: a folder without one is not a game
//   LocalGames/.incoming/<id>/    a copy on its way in, a Mac game's too: Staging lists what is in it at once
// One rule for kinds: a URL ending in .app is a Mac game, any other a Windows game's folder. Everything here blocks.
struct WindowsGame: Codable, Equatable {
    var exe: String?          // "Game/x.exe", or "pfx/drive_c/…" once installed
    var added = Date()        // no file that came with the game is newer
    var alone = false         // one .exe, nothing beside it
    var installer: Bool?      // its next start installs
}

enum LocalGames {
    enum Found: Equatable { case games([GameChoice.Program]), needsFiles(WindowsProgram.Missing), installer, nothing(String) }
    enum Clash { case ask, replace, keepBoth }
    struct Taken: Error { let game: URL }
    struct Failure: LocalizedError { let errorDescription: String?; init(_ words: String) { errorDescription = words } }

    // What a tile shows, and the key of its settings. Only .app comes off: "Mr. Shifty" is a folder's whole name.
    static func name(of game: URL) -> String {
        game.pathExtension == "app" ? game.deletingPathExtension().lastPathComponent : game.lastPathComponent
    }

    static func windows(at game: URL) -> WindowsGame? {
        (try? Data(contentsOf: game.appendingPathComponent("game.json"))).flatMap { try? JSONDecoder().decode(WindowsGame.self, from: $0) }
    }
    static func list(_ group: URL) -> [URL: WindowsGame] { [:] }

    // Before any copy. engine: the Windows engine's folder; nil: not set up, no check for missing files. tapped: the .exe
    // picked before MacShack asked for its folder.
    static func look(at picked: URL, engine: URL?, tapped: String?) -> Found { .nothing("Not written yet.") }

    // Blocks. The new game's folder, or a Mac game's .app in Staging, ready to prepare. progress: false cancels
    // (CancellationError). Taken: the name is there already and clash is .ask.
    static func add(_ picked: URL, program: GameChoice.Program, clash: Clash, group: URL, staging: URL,
                    progress: @escaping (_ step: String, _ done: Int64, _ total: Int64) -> Bool) throws -> URL {
        throw Failure("Not written yet.")
    }

    static func programs(of game: URL) -> [String] { [] }       // for Choose Program…, as WindowsGame.exe spells them
    static func choose(_ exe: String, at game: URL) throws {}
    static func delete(_ game: URL, saves: Bool) throws {}      // saves: they go too
    static func cleanUp(_ group: URL) {}                        // once per start, never while adding
    // What MacShack Play is asked (ShackPlayStart "run"); nil: its program is gone.
    static func query(at game: URL, engine: String, screen: String, fps: String) -> [String: String]? { nil }
}
