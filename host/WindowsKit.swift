import Foundation

// Windows games' pieces (docs/windows-games.md; windows-kit/README.md): what is downloaded and from whom,
// and how it is laid out in the App Group's Windows folder for MacShack Play. No UI and no signing here
// (WindowsSetup.swift), so the Mac check runs all of it: host/probe/test_windows_setup.swift.
enum WindowsKit {
    struct Download: Equatable {
        let name: String, url: URL, sha256: String
        var file: String { url.lastPathComponent }
    }

    // Will Faust's release, as he publishes it (GPL-3.0-or-later): only its engine is kept. Since 0.2.0 the engine is the
    // app's executable, which layOut makes a library MacShack Play can load (ShackPrep: the Mach-O header only).
    static let madeiraVersion = "0.3.23"
    static let madeira = Download(name: "Madeira \(madeiraVersion)",
                                  url: URL(string: "https://github.com/willfaust/Madeira/releases/download/v0.3.23/Madeira-0.3.23.ipa")!,
                                  sha256: "5f00b818f52b98952b84dd5f21f05fa627799818d594160f9695f1e14306364a")
    static let engineLibrary = "MadeiraEngine.dylib"   // what MacShack Play opens (play/MadeiraEngine.m)
    // Apple's Game Porting Toolkit whose redist files the kit carries (windows-kit/d3dmetal/build.sh).
    static let d3dmetalVersion = "4.0b4"
    // windows-kit/release.sh's zip, a release of this repository (GPL-3.0; its SOURCE names its exact source).
    static let kitVersion = 4
    static let kit = Download(name: "MacShack Windows kit \(kitVersion)",
                              url: URL(string: "https://github.com/Jfishin/MacShack/releases/download/windows-kit-4/macshack-windows-kit-4.zip")!,
                              sha256: "40726abc95830a2117bef3a0f74849b513d4dc8cd9005e414985e9793b871f99")
    // Valve's Steam client packages NotProton v1.0.3 takes Steam's Windows files from (its valve-packages.manifest), from
    // the CDN Steam setup uses (SteamSetup.cdn). Downloaded on this device, never redistributed.
    static let valveCDN = URL(string: "https://client-update.fastly.steamstatic.com/")!
    static let valvePackages = [
        Download(name: "Valve's bins_misc_ubuntu12", url: valveCDN.appendingPathComponent("bins_misc_ubuntu12.zip.3f92810725ee673827371a0470cd4f8c7ea8cfae"),
                 sha256: "026b984726c728bbf81ae3ba16623bcd96e2bf837a859c235acf0ee279d940fd"),
        Download(name: "Valve's bins_win64", url: valveCDN.appendingPathComponent("bins_win64.zip.36f5d9202e79ab2aa3e3c5902e84bbd799d31fc0"),
                 sha256: "93f5b6bea0267fd85dc8cc823fdab5c5fb55d7f3a1deab0598acefef0e133bce"),
    ]
    struct ValveFile { let name: String, package: Int, path: String, sha256: String }   // package: index in valvePackages
    static let valveFiles = [
        ValveFile(name: "steamclient64.dll", package: 0, path: "steamclient64.dll", sha256: "caba4826aa3501039d095aee1843a6bfb270fb43a3ab4455b2d6733223579fee"),
        ValveFile(name: "tier0_s64.dll", package: 1, path: "tier0_s64.dll", sha256: "30f7bb8d9b86006852493c26124ba253bd9e7ffd40a8b3c7254f86a9032c3be3"),
        ValveFile(name: "vstdlib_s64.dll", package: 1, path: "vstdlib_s64.dll", sha256: "99efb4c2ad47f90c803b5ee0bd6424916b28facb9fa2568845b1b1f58a36062a"),
    ]
    // The kit first: a kit not (yet) published fails before the 426 MB Madeira download. layOut reads the cache by file name.
    static var downloads: [Download] { [kit, madeira] + valvePackages }

    // From Madeira's app: its engine and the files it reads beside it (gl: desktop OpenGL through Zink, d3d9 on wined3d;
    // compat: LuaJIT for LÖVE games; fonts, openal, soundfont: since 0.3; fonts-zh: by 0.3.23, for the launch option
    // MADEIRA_GAME_LOCALE=zh-CN). Of vulkan, Wine's own two: without winevulkan.dll its vulkan-1.dll finds no function, and a game
    // that asked for one calls address 0 (Tiny Fortress, Godot 4, 2026-12-29; play/MadeiraEngine.m, MADEIRA_VULKAN_OFF_ICD).
    // Not: the rest of vulkan (DXVK, vkd3d-proton), opencl and x86_64-opengl (opt-in in madeira.cfg), its Linux engine,
    // Madeira's own app, extensions and frameworks.
    static let engineItems = ["Madeira", "default.metallib", "aarch64-windows", "arm64ec-windows", "i386-windows", "gl", "compat",
                              "fonts-arial", "fonts-ja", "fonts-zh", "openal", "soundfont",
                              "vulkan/arm64ec-windows/winevulkan.dll", "vulkan/arm64ec-windows/vulkan-1.dll",
                              "nls", "d3d12", "prefix-template.tar.gz", "cacert.pem", "legal", "licenses"]

    // Who made each piece: shown before anything downloads (WindowsGamesView).
    struct Credit: Identifiable {
        let piece: String, maker: String, license: String, link: URL
        var id: String { piece }
    }
    static let credits = [
        Credit(piece: "Windows engine (Wine, FEX and DXMT inside)", maker: "Madeira, by Will Faust",
               license: """
                   GPL-3.0-or-later with the Madeira Converter Exception; Wine LGPL-2.1-or-later.
                   Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games)
                   (GPL-3.0) and from MetalSharp by BOR1NG (AGPL-3.0).
                   """,
               link: URL(string: "https://github.com/willfaust/Madeira")!),
        Credit(piece: "Steam bridge for Windows games", maker: "NotProton", license: "GPL-3.0",
               link: URL(string: "https://github.com/NotProtonNot/NotProton")!),
        Credit(piece: "lsteamclient and steam.exe", maker: "Valve's Proton, through NotProton",
               license: "Steamworks SDK license; BSD-3-Clause", link: URL(string: "https://github.com/ValveSoftware/Proton")!),
        Credit(piece: "Steam's Windows files", maker: "Valve, downloaded from Valve", license: "Steam Subscriber Agreement",
               link: URL(string: "https://store.steampowered.com/subscriber_agreement/")!),
        Credit(piece: "D3DMetal engine (Direct3D 11 and 12)", maker: "Apple's Game Porting Toolkit \(d3dmetalVersion), unmodified",
               license: "Apple's Game Porting Toolkit license: non-commercial use and distribution only",
               link: URL(string: "https://developer.apple.com/games/game-porting-toolkit/")!),
        Credit(piece: "Kit build and helpers", maker: "MacShack", license: "GPL-3.0-or-later (windows-kit/)",
               link: URL(string: "https://github.com/Jfishin/MacShack/tree/main/windows-kit")!),
    ]

    // Windows/setup.json, written last (WindowsSetup): its presence is "set up" (ShackWindowsGamesSetUp).
    // `layout` goes up when layOut takes other files from the same downloads (2: Vulkan's): that is an update, too.
    struct Stamp: Codable, Equatable { var madeira: String; var kit: Int; var sha256: [String: String]; var layout: Int? }
    static var stamp: Stamp {
        Stamp(madeira: madeiraVersion, kit: kitVersion, sha256: Dictionary(uniqueKeysWithValues: downloads.map { ($0.file, $0.sha256) }), layout: 2)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// `root` (Windows.new) from the verified downloads in `cache`: engine/ shaped as Madeira's app bundle (its engine
    /// items; the kit's lsteamclient halves and steamapi-test.exe; steam/ with Valve's three files and the kit's steam.exe,
    /// msi.dll, macshack-launch.exe), NotProton's detour in its ntdll.dll, kit/ with the kit's notices. `unzip` is
    /// ShackSteamUnzip (nil on success). Returns the Mach-O libraries to sign for MacShack Play.
    static func layOut(cache: URL, into root: URL, unzip: (String, String) -> String?) throws -> [URL] {
        let fm = FileManager.default
        let engine = root.appendingPathComponent("engine"), kitDir = root.appendingPathComponent("kit")
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: engine, withIntermediateDirectories: true)
        func unpack(_ download: Download, into dir: URL) throws {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let failure = unzip(cache.appendingPathComponent(download.file).path, dir.path) { throw Failure("\(download.name): \(failure)") }
        }
        // Madeira's engine, out of its app.
        let ipa = root.appendingPathComponent("ipa"), app = ipa.appendingPathComponent("Payload/Madeira.app")
        try unpack(madeira, into: ipa)
        for item in engineItems where fm.fileExists(atPath: app.appendingPathComponent(item).path) {
            let to = engine.appendingPathComponent(item)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: app.appendingPathComponent(item), to: to)
        }
        try fm.removeItem(at: ipa)
        // The engine: Madeira's app executable as a library, its code and data unchanged.
        let executable = engine.appendingPathComponent("Madeira")
        guard fm.fileExists(atPath: executable.path) else { throw Failure("\(madeira.name) has no Madeira executable") }
        do {
            try ShackPrep.libraryFromExecutable(atPath: executable.path, outputPath: engine.appendingPathComponent(engineLibrary).path,
                                                installName: "@rpath/\(engineLibrary)")
        } catch { throw Failure("\(madeira.name)'s engine: \(error.localizedDescription)") }
        try fm.removeItem(at: executable)
        // The kit: its pieces where the engine and Play look for them, its notices and the detour in kit/.
        try unpack(kit, into: kitDir)
        for dir in ["steam", "aarch64-unix"] { try fm.createDirectory(at: engine.appendingPathComponent(dir), withIntermediateDirectories: true) }
        for piece in ["arm64ec-windows/lsteamclient.dll", "aarch64-unix/lsteamclient.so", "steamapi-test.exe",
                      "steam/steam.exe", "steam/msi.dll", "steam/macshack-launch.exe"] {
            try fm.moveItem(at: kitDir.appendingPathComponent(piece), to: engine.appendingPathComponent(piece))
        }
        // 32-bit games: their steam_api.dll loads steamclient.dll from the Steam folder, where the kit's lsteamclient stands in
        // for Valve's (which needs Valve's tier0_s and vstdlib_s and a detour in the i386 ntdll.dll).
        try fm.moveItem(at: kitDir.appendingPathComponent("i386-windows/steamclient.dll"), to: engine.appendingPathComponent("steam/steamclient.dll"))
        // Valve's three files, each checked against NotProton's pin.
        for (index, package) in valvePackages.enumerated() {
            let dir = root.appendingPathComponent("valve\(index)")
            try unpack(package, into: dir)
            for file in valveFiles where file.package == index {
                let from = dir.appendingPathComponent(file.path)
                guard SteamClientManifest.sha256(of: from) == file.sha256 else { throw Failure("Valve's \(file.name) does not match its pin") }
                try fm.moveItem(at: from, to: engine.appendingPathComponent("steam/\(file.name)"))
            }
            try fm.removeItem(at: dir)
        }
        _ = try applyPatch(Data(contentsOf: kitDir.appendingPathComponent("ntdll.patch.json")), under: engine)
        // The second engine, for "MacShack Play (D3DMetal)": the first one with Apple's D3DMetal in place of DXMT.
        let d3dm = root.appendingPathComponent("engine-d3dm")
        try layOutD3DMetal(kit: kitDir.appendingPathComponent("d3dmetal"), engine: engine, into: d3dm)
        return libraries(in: engine) + libraries(in: d3dm)
    }

    // GPTK's Direct3D dlls that replace DXMT's in the D3DMetal engine (their unix half: GPTK's libd3dshared.dylib).
    // nvngx is what a game's DLSS asks for: D3DMetal answers it with MetalFX (Apple's Read Me has it renamed so).
    static let gptkDlls = ["dxgi": "dxgi", "d3d10": "d3d10", "d3d11": "d3d11", "d3d12": "d3d12", "d3d12core": "d3d12core",
                           "nvapi64": "nvapi64", "nvngx": "nvngx-on-metalfx"]

    /// engine-d3dm: `engine` copied (an APFS clone), then from the kit's d3dmetal/ folder:
    /// - the engine library made from Madeira with windows-kit/d3dmetal/madeira-d3dmetal.patch (it loads GPTK's unixlibs
    ///   from the engine's Frameworks/), as layOut makes the first one;
    /// - Frameworks/: Apple's D3DMetal.framework, its libraries and libd3dshared.dylib, shipped in the kit as Apple
    ///   publishes them and made iOS libraries here, on this device (ShackPrep: the arm64 slice, iOS build version,
    ///   AppKit and CoreAnalytics to the kit's two small stand-ins, _confstr to the stand-in's _d3dmcfs);
    /// - GPTK's dlls over DXMT's, and Wine's xpsprint.dll (built from Madeira's Wine; ANIMAL WELL imports it).
    static func layOutD3DMetal(kit: URL, engine: URL, into d3dm: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: d3dm)
        try fm.copyItem(at: engine, to: d3dm)
        let library = d3dm.appendingPathComponent(engineLibrary)
        try fm.removeItem(at: library)
        do {
            try ShackPrep.libraryFromExecutable(atPath: kit.appendingPathComponent("Madeira").path, outputPath: library.path,
                                                installName: "@rpath/\(engineLibrary)")
        } catch { throw Failure("the D3DMetal engine: \(error.localizedDescription)") }
        let lib = kit.appendingPathComponent("gptk/redist/lib"), version = lib.appendingPathComponent("external/D3DMetal.framework/Versions/A")
        let frameworks = d3dm.appendingPathComponent("Frameworks"), framework = frameworks.appendingPathComponent("D3DMetal.framework")
        // A shallow iOS bundle: everything at its top, no Resources/ (with one, NSBundle looks for D3DMetal's
        // metallibs in there and D3DMetal's newLibraryWithFile: gets nil).
        try fm.createDirectory(at: framework, withIntermediateDirectories: true)
        // `up`: from the library's folder to Frameworks/, where the stand-ins are.
        func prepare(_ from: URL, to: URL, up: String, id: String? = nil, links: [String: String] = [:]) throws {
            var map = ["*": "",   // Apple's own libraries, as on a Mac: no Mac-game shim
                       // libdxccontainer dlopens "libdxcompiler.dylib" by name, found through its rpaths: Apple's
                       // points into the macOS framework, these files' own folder here
                       "/System/Library/Frameworks/D3DMetal.framework/Resources": "@loader_path",
                       "\"/System/Library/Frameworks/D3DMetal.framework/Resources\"": "@loader_path",
                       "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit": "@loader_path/\(up)libd3dm_appkit.dylib",
                       "/System/Library/PrivateFrameworks/CoreAnalytics.framework/Versions/A/CoreAnalytics": "@loader_path/\(up)libd3dm_coreanalytics.dylib"]
            if let id { map["/System/Library/Frameworks/D3DMetal.framework/Versions/A/D3DMetal"] = id }
            map.merge(links) { $1 }
            do {
                try ShackPrep.prepareBinary(atPath: from.path, outputPath: to.path, executableDirectory: from.deletingLastPathComponent().path,
                                            mainExecutable: false, loaderPathShift: nil, linkMap: map)
            } catch { throw Failure("GPTK's \(from.lastPathComponent): \(error.localizedDescription)") }
        }
        let binary = framework.appendingPathComponent("D3DMetal")
        try prepare(version.appendingPathComponent("D3DMetal"), to: binary, up: "../", id: "@rpath/D3DMetal.framework/D3DMetal",
                    links: ["@rpath/libdxccontainer.dylib": "@loader_path/libdxccontainer.dylib",   // its rpaths name Resources/
                            "@rpath/libmetalirconverter.dylib": "@loader_path/libmetalirconverter.dylib"])
        do {   // iOS's confstr(_CS_DARWIN_USER_CACHE_DIR) is "": the stand-in answers Library/Caches/
            try ShackPrep.renameImport(atPath: binary.path, from: "_confstr", to: "_d3dmcfs")
        } catch { throw Failure("GPTK's D3DMetal: \(error.localizedDescription)") }
        let resources = try fm.contentsOfDirectory(at: version.appendingPathComponent("Resources"), includingPropertiesForKeys: nil)
        for file in resources.sorted(by: { $0.path < $1.path }) {
            switch file.pathExtension {
            case "dylib": try prepare(file, to: framework.appendingPathComponent(file.lastPathComponent), up: "../")
            case "metallib": try fm.copyItem(at: file, to: framework.appendingPathComponent(file.lastPathComponent))
            default: if file.lastPathComponent == "LICENSE" { try fm.copyItem(at: file, to: framework.appendingPathComponent("LICENSE")) }
            }
        }
        let info: [String: Any] = ["CFBundleIdentifier": "com.apple.D3DMetal", "CFBundleExecutable": "D3DMetal", "CFBundleName": "D3DMetal",
                                   "CFBundlePackageType": "FMWK", "CFBundleShortVersionString": d3dmetalVersion,
                                   "CFBundleVersion": d3dmetalVersion, "CFBundleSupportedPlatforms": ["iPhoneOS"], "MinimumOSVersion": "16.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: framework.appendingPathComponent("Info.plist"))
        try prepare(lib.appendingPathComponent("external/libd3dshared.dylib"), to: frameworks.appendingPathComponent("libd3dshared.dylib"), up: "")
        for stub in ["libd3dm_appkit.dylib", "libd3dm_coreanalytics.dylib"] {
            try fm.copyItem(at: kit.appendingPathComponent(stub), to: frameworks.appendingPathComponent(stub))
        }
        for (name, file) in gptkDlls {
            for arch in ["aarch64-windows", "arm64ec-windows"] {
                let to = d3dm.appendingPathComponent("\(arch)/\(name).dll")
                try? fm.removeItem(at: to)
                try fm.copyItem(at: lib.appendingPathComponent("wine/aarch64-windows/\(file).dll"), to: to)
            }
        }
        let xps = d3dm.appendingPathComponent("arm64ec-windows/xpsprint.dll")
        try? fm.removeItem(at: xps)
        try fm.copyItem(at: kit.appendingPathComponent("xpsprint.dll"), to: xps)
        let notices = d3dm.appendingPathComponent("licenses/gptk")
        try fm.createDirectory(at: notices, withIntermediateDirectories: true)
        for notice in ["License.rtf", "Acknowledgements.rtf"] {
            try fm.copyItem(at: kit.appendingPathComponent("gptk/\(notice)"), to: notices.appendingPathComponent(notice))
        }
    }

    /// The Mach-O files under `engine` (the engine, d3d12's, lsteamclient.so): what MacShack Play loads, so what is signed.
    static func libraries(in engine: URL) -> [URL] {
        let walk = FileManager.default.enumerator(at: engine, includingPropertiesForKeys: [.isRegularFileKey])
        return (walk?.allObjects as? [URL] ?? []).filter { url in
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let file = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? file.close() }
            let magic = (try? file.read(upToCount: 4)) ?? Data()
            return magic == Data([0xcf, 0xfa, 0xed, 0xfe]) || magic == Data([0xca, 0xfe, 0xba, 0xbe])   // thin arm64, universal
        }.sorted { $0.path < $1.path }
    }

    private struct Patch: Decodable {
        struct Write: Decodable { let offset: Int; let bytes: String }
        let file: String, original: String, result: String
        let writes: [Write]
    }

    /// The kit's ntdll.patch.json applied under `engine`: the original's sha256 checked first and the result's after;
    /// "already patched" when the file is the result already.
    static func applyPatch(_ json: Data, under engine: URL) throws -> String {
        let patch = try JSONDecoder().decode(Patch.self, from: json)
        guard !patch.file.split(separator: "/").contains("..") else { throw Failure("the kit's patch names \(patch.file)") }
        let url = engine.appendingPathComponent(patch.file)
        let now = SteamClientManifest.sha256(of: url)
        if now == patch.result { return "already patched" }
        guard now == patch.original else { throw Failure("\(patch.file) is not the file the kit's patch is for") }
        var data = try Data(contentsOf: url)
        for write in patch.writes {
            guard let bytes = Data(hex: write.bytes), write.offset >= 0, write.offset + bytes.count <= data.count else {
                throw Failure("\(patch.file): a write of the kit's patch lies outside the file")
            }
            data.replaceSubrange(write.offset ..< write.offset + bytes.count, with: bytes)
        }
        let fresh = url.appendingPathExtension("new")
        try data.write(to: fresh)
        guard SteamClientManifest.sha256(of: fresh) == patch.result else {
            try? FileManager.default.removeItem(at: fresh)
            throw Failure("\(patch.file): the patched file is not the kit's result")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: fresh)
        return "patched \(patch.writes.count) range(s)"
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(hex.count / 2)
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let byte = UInt8(hex[i ..< j], radix: 16) else { return nil }
            bytes.append(byte)
            i = j
        }
        self.init(bytes)
    }
}
