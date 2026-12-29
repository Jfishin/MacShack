// Mac check for host/WindowsKit.swift: the downloads and their pins, the layout MacShack Play reads, NotProton's ntdll
// detour (applied once, "already patched" after, refused on another file), the libraries to sign, the credits.
// Downloads Madeira's IPA and Valve's two packages once into ~/Library/Caches/MacShackWindowsSetupTest; the kit zip is
// the argument: the windows-kit-4 release's macshack-windows-kit-4.zip, or windows-kit/release.sh's build of it. From
// the repository root:
// clang -fobjc-arc -c host/ShackSteamSetup.m -o /tmp/ss.o && clang -fobjc-arc -c host/ShackPrep.m -o /tmp/sp.o && \
//   swiftc -parse-as-library -import-objc-header host/probe/windows_setup_bridge.h host/VDFParser.swift \
//   host/SteamClientManifest.swift host/WindowsKit.swift host/probe/test_windows_setup.swift /tmp/ss.o /tmp/sp.o \
//   -larchive -o /tmp/t && /tmp/t windows-kit/build/macshack-windows-kit-4.zip
// Expect `windows setup ok`.
import Foundation

@main struct TestWindowsSetup {
    static func check(_ ok: Bool, _ what: String) { if !ok { print("FAIL: \(what)"); exit(1) } }
    static let fm = FileManager.default

    static func main() async {
        guard CommandLine.arguments.count > 1 else { print("usage: t <macshack-windows-kit-N.zip>"); exit(2) }
        let cache = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/MacShackWindowsSetupTest")
        try! fm.createDirectory(at: cache, withIntermediateDirectories: true)
        // The kit from the argument, the rest from their makers, as the device gets them.
        let kitCopy = cache.appendingPathComponent(WindowsKit.kit.file)
        try? fm.removeItem(at: kitCopy)
        try! fm.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[1]), to: kitCopy)
        check(WindowsKit.downloads.first == WindowsKit.kit, "the kit is fetched first: an unpublished kit fails before Madeira's 426 MB")
        for d in WindowsKit.downloads where d != WindowsKit.kit {
            let file = cache.appendingPathComponent(d.file)
            if SteamClientManifest.sha256(of: file) == d.sha256 { continue }
            print("downloading \(d.name)")
            let (tmp, response) = try! await URLSession.shared.download(from: d.url)
            check((response as? HTTPURLResponse)?.statusCode == 200, "\(d.url) answers 200")
            try? fm.removeItem(at: file)
            try! fm.moveItem(at: tmp, to: file)
        }
        for d in WindowsKit.downloads {
            check(SteamClientManifest.sha256(of: cache.appendingPathComponent(d.file)) == d.sha256, "\(d.name) matches its pin")
            check(d.url.scheme == "https", "\(d.name) comes over https")
        }

        let root = fm.temporaryDirectory.appendingPathComponent("windows-setup-\(UUID().uuidString)/Windows.new")
        let libraries = try! WindowsKit.layOut(cache: cache, into: root, unzip: { ShackSteamUnzip($0, $1) })
        let engine = root.appendingPathComponent("engine")
        let laidOut = WindowsKit.engineItems.map { $0 == "Madeira" ? WindowsKit.engineLibrary : $0 }
            + ["arm64ec-windows/lsteamclient.dll", "aarch64-unix/lsteamclient.so", "steam/steamclient.dll", "steamapi-test.exe",
               "steam/steam.exe", "steam/msi.dll", "steam/macshack-launch.exe"]
            + WindowsKit.valveFiles.map { "steam/\($0.name)" }
        for item in laidOut { check(fm.fileExists(atPath: engine.appendingPathComponent(item).path), "engine/\(item) is laid out") }
        check(!fm.fileExists(atPath: engine.appendingPathComponent("Madeira").path), "Madeira's executable is gone, made a library")
        let header = try! FileHandle(forReadingFrom: engine.appendingPathComponent(WindowsKit.engineLibrary)).read(upToCount: 16)!
        check(header.withUnsafeBytes { $0.load(fromByteOffset: 12, as: UInt32.self) } == 6, "the engine is an MH_DYLIB")
        for notice in ["LICENSE", "NOTICE", "SOURCE", "notproton/NOTICE", "ntdll.patch.json", "licenses/madeira/THIRD-PARTY-NOTICES.md",
                       "licenses/madeira/LICENSE-BCD.md", "licenses/madeira/LICENSES/AGPL-3.0.txt",
                       "licenses/madeira/app/Madeira/licenses/THIRD-PARTY-NOTICES.txt",
                       "licenses/madeira/app/Madeira/licenses/LLVM-Apache-2.0-with-exception.txt",
                       "licenses/madeira/app/Madeira/legal/PLAYPORT.txt",
                       "licenses/madeira/app/Madeira/soundfont/LICENSE-TinySoundFont.txt",
                       "licenses/madeira-freetype.txt", "licenses/madeira-vixl.txt", "licenses/madeira-unordered_dense.txt", "licenses/madeira-dxvk.txt"] {
            check(fm.fileExists(atPath: root.appendingPathComponent("kit/\(notice)").path), "kit/\(notice) is kept")
        }
        let base = root.resolvingSymlinksInPath().path + "/"
        let names = libraries.map { $0.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "") }
        check(names.contains("engine/\(WindowsKit.engineLibrary)") && names.contains("engine/aarch64-unix/lsteamclient.so"), "the engine and lsteamclient.so are to be signed: \(names)")
        check(!names.contains { $0.hasSuffix(".dll") || $0.hasSuffix(".exe") }, "no Windows file is to be signed")

        // The D3DMetal engine: the first one plus the patched Madeira and GPTK's files, made iOS libraries here.
        let d3dm = root.appendingPathComponent("engine-d3dm"), kitD3DM = root.appendingPathComponent("kit/d3dmetal")
        func bytes(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }
        func thin(_ url: URL) -> Bool { bytes(url).prefix(4) == Data([0xcf, 0xfa, 0xed, 0xfe]) }
        let fw = "Frameworks/D3DMetal.framework", d3dmLibraries = [WindowsKit.engineLibrary, "\(fw)/D3DMetal",
            "\(fw)/libdxccontainer.dylib", "\(fw)/libdxcompiler.dylib", "\(fw)/libdxilconv.dylib",
            "\(fw)/libmetalirconverter.dylib", "Frameworks/libd3dshared.dylib", "Frameworks/libd3dm_appkit.dylib",
            "Frameworks/libd3dm_coreanalytics.dylib", "aarch64-unix/lsteamclient.so"]
        for item in d3dmLibraries {
            check(thin(d3dm.appendingPathComponent(item)), "engine-d3dm/\(item) is a thin arm64 library")
            check(names.contains("engine-d3dm/\(item)"), "engine-d3dm/\(item) is to be signed")
        }
        check(bytes(d3dm.appendingPathComponent(WindowsKit.engineLibrary)).range(of: Data("GPTK (D3DMetal)".utf8)) != nil, "engine-d3dm's engine loads GPTK's unixlibs")
        check(bytes(engine.appendingPathComponent(WindowsKit.engineLibrary)).range(of: Data("GPTK (D3DMetal)".utf8)) == nil, "the first engine is Madeira as published")
        let d3dmetal = bytes(d3dm.appendingPathComponent("\(fw)/D3DMetal"))
        check(d3dmetal.range(of: Data("@loader_path/../libd3dm_appkit.dylib".utf8)) != nil && d3dmetal.range(of: Data("AppKit.framework".utf8)) == nil, "D3DMetal links the AppKit stand-in")
        check(d3dmetal.range(of: Data("_d3dmcfs\0".utf8)) != nil, "D3DMetal's _confstr is the stand-in's _d3dmcfs")
        check(!fm.fileExists(atPath: d3dm.appendingPathComponent("\(fw)/Resources").path), "D3DMetal.framework is a shallow bundle: no Resources/, or NSBundle misses its metallibs")
        check(d3dmetal.range(of: Data("@loader_path/libdxccontainer.dylib\0".utf8)) != nil
              && d3dmetal.range(of: Data("@loader_path/libmetalirconverter.dylib\0".utf8)) != nil, "D3DMetal links its compiler libraries beside it")
        let container = bytes(d3dm.appendingPathComponent("\(fw)/libdxccontainer.dylib"))
        check(container.range(of: Data("@loader_path\0".utf8)) != nil && container.range(of: Data("/System/Library/Frameworks/D3DMetal".utf8)) == nil,
              "libdxccontainer finds libdxcompiler.dylib beside it (its rpath is @loader_path)")
        check(d3dmetal.range(of: Data("/System/Library/Frameworks/Metal.framework/Metal\0".utf8)) != nil
              && d3dmetal.range(of: Data("libShack".utf8)) == nil, "D3DMetal links iOS's own Metal, no Mac-game shim")
        for item in d3dmLibraries where item.hasPrefix("Frameworks/") && !item.contains("libd3dm_") {
            check(bytes(d3dm.appendingPathComponent(item)).range(of: Data("libShack".utf8)) == nil, "engine-d3dm/\(item) links no Mac-game shim")
        }
        for item in ["\(fw)/Info.plist", "\(fw)/LICENSE", "\(fw)/default.metallib", "\(fw)/MPLShaders.metallib", "arm64ec-windows/xpsprint.dll",
                     "licenses/gptk/License.rtf", "licenses/gptk/Acknowledgements.rtf", "steam/steam.exe", "nls"] {
            check(fm.fileExists(atPath: d3dm.appendingPathComponent(item).path), "engine-d3dm/\(item) is laid out")
        }
        for (name, file) in WindowsKit.gptkDlls {
            let apple = bytes(kitD3DM.appendingPathComponent("gptk/redist/lib/wine/aarch64-windows/\(file).dll"))
            check(!apple.isEmpty && bytes(d3dm.appendingPathComponent("aarch64-windows/\(name).dll")) == apple
                  && bytes(d3dm.appendingPathComponent("arm64ec-windows/\(name).dll")) == apple, "GPTK's \(name).dll replaces DXMT's")
            check(bytes(engine.appendingPathComponent("arm64ec-windows/\(name).dll")) != apple, "the first engine keeps its own \(name).dll")
        }
        check(bytes(d3dm.appendingPathComponent("arm64ec-windows/ntdll.dll")) == bytes(engine.appendingPathComponent("arm64ec-windows/ntdll.dll")), "engine-d3dm has the detoured ntdll.dll")

        // The detour: in once (layOut applied it), and refused on a file it is not for.
        let patch = try! Data(contentsOf: root.appendingPathComponent("kit/ntdll.patch.json"))
        check((try? WindowsKit.applyPatch(patch, under: engine)) == "already patched", "the detour is in once")
        let other = fm.temporaryDirectory.appendingPathComponent("windows-setup-other-\(UUID().uuidString)")
        try! fm.createDirectory(at: other.appendingPathComponent("arm64ec-windows"), withIntermediateDirectories: true)
        try! Data("not ntdll".utf8).write(to: other.appendingPathComponent("arm64ec-windows/ntdll.dll"))
        check((try? WindowsKit.applyPatch(patch, under: other)) == nil, "the detour refuses another ntdll.dll")

        check(WindowsKit.credits[0].license.components(separatedBy: "\n").contains("Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games)"),
              "BCD's line as its license words it (LICENSE-BCD.md, 4b)")
        check(WindowsKit.credits.count == 6 && WindowsKit.credits.allSatisfy { $0.link.scheme == "https" }, "six credits, each with a link")
        check(WindowsKit.stamp.sha256.count == WindowsKit.downloads.count, "the stamp names every download")
        for dir in [engine, d3dm] {   // both engines answer a game that asks for Vulkan
            let vulkan = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("vulkan/arm64ec-windows").path))?.sorted()
            check(vulkan == ["vulkan-1.dll", "winevulkan.dll"], "\(dir.lastPathComponent) has Wine's two Vulkan files only")
            check(bytes(dir.appendingPathComponent(WindowsKit.engineLibrary)).range(of: Data("MADEIRA_VULKAN_OFF_ICD".utf8)) != nil, "\(dir.lastPathComponent) knows the switch")
        }
        let old = try! JSONDecoder().decode(WindowsKit.Stamp.self, from: Data(#"{"madeira":"0.3.23","kit":4,"sha256":{}}"#.utf8))
        var same = WindowsKit.stamp; same.layout = nil
        check(old.layout == nil && same != WindowsKit.stamp, "a setup from before layout 2 is offered the update")
        try? fm.removeItem(at: root.deletingLastPathComponent())
        try? fm.removeItem(at: other)
        print("windows setup ok")
    }
}
