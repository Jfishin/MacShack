import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a Windows program's file says about itself. Read, never run. The file is a stranger's and every offset in it is his
/// word, so each read goes through u16, u32 or part, which answer nil outside the file, and every list has an end.
struct WindowsProgram {
    enum Refusal: Error, Equatable { case notWindows, sixteenBit, damaged }
    enum Installer { case inno, nsis, other }
    enum Missing: Equatable { case beside(String), inWindows(String) }   // a file of the game's, or one of Windows' own

    let machine, subsystem: Int         // 0x8664 x64, 0x14C x86, 0xAA64 ARM64; 2 opens windows, 3 is a console program
    private let data: Data
    private let tables: [Int]           // where its tables (imports, resources...) are, as addresses in memory
    private let sections: [(name: String, address: Int, start: Int, size: Int, code: Bool)]
    private let end: Int                // of the program itself; installers and one-file games keep their data behind it

    init(_ file: Data) throws {
        guard file.u16(0) == 0x5A4D, let pe = file.u32(0x3C), let mark = file.u32(pe) else { throw Refusal.notWindows }
        guard mark == 0x4550 else { throw mark & 0xFFFF == 0x454E ? Refusal.sixteenBit : Refusal.notWindows }
        let opt = pe + 24, magic = file.u16(opt)
        guard magic == 0x10B || magic == 0x20B, let machine = file.u16(pe + 4), let count = file.u16(pe + 6),
              let optSize = file.u16(pe + 20), let subsystem = file.u16(opt + 68) else { throw Refusal.damaged }
        let first = opt + (magic == 0x20B ? 112 : 96)
        tables = (0..<min(file.u32(first - 4) ?? 0, 16)).map { file.u32(first + $0 * 8) ?? 0 }
        sections = try (0..<min(count, 96)).map { i in
            let at = opt + optSize + i * 40
            // A section that ends behind the file: a download that stopped. Wine lets one page pass, so this does too.
            guard let name = file.part(at, 8), let address = file.u32(at + 12), let size = file.u32(at + 16),
                  let start = file.u32(at + 20), let flags = file.u32(at + 36),
                  size == 0 || start + size - file.count <= 4096 else { throw Refusal.damaged }
            return (String(decoding: name.prefix { $0 != 0 }, as: UTF8.self), address, start, size, flags & 0x2000_0000 != 0)
        }
        end = sections.map { $0.start + $0.size }.max() ?? 0
        (data, self.machine, self.subsystem) = (file, machine, subsystem)
    }

    var isDotNet: Bool { tables.count > 14 && tables[14] != 0 }     // .NET Framework; .NET 5 and later have a starter of plain code

    /// A setup program or self-extractor, by marks where such files keep them. Never looked for in the whole file: games
    /// can read .zip and .7z files and have those marks in their code.
    var installer: Installer? {
        if innoData != nil { return .inno }
        if sections.contains(where: { $0.name == ".wixburn" }) { return .other }
        guard let head = data.part(end, 20) else { return nil }
        // NSIS's flags: 1 is its uninstaller; 2 (silent) and 4 (unchecked) are games packed into one .exe, as Electron does.
        if head.dropFirst(4) == Data([0xEF, 0xBE, 0xAD, 0xDE]) + Data("NullsoftInst".utf8) {
            return head.first! & 7 == 0 ? .nsis : nil
        }
        // 7-Zip's archive, or the text for its setup before it, and WinRAR's
        let marks = [Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]), Data(";!@Install@!".utf8), Data("Rar!\u{1A}\u{7}".utf8)]
        return marks.contains { head.range(of: $0) != nil } ? .other : nil
    }
    /// Where Inno Setup's data starts in its installer, 0: in a file beside it. Its uninstaller has no such table.
    private var innoData: Int? {
        guard let table = resource(10, 11111), table.starts(with: Data("rDlPtS".utf8)) else { return nil }
        return table.u32(table.u32(12) == 2 ? 48 : 36)
    }

    // MARK: what it can't start without

    /// What this program needs and `has` doesn't know: a DLL Windows loads before it starts, or its engine's own files.
    /// nil only says that nothing is known to be missing. `has` is asked with lowercase names: the files and folders beside
    /// the program, and the Windows engine's files for its processor; nil: not beside it, and the engine isn't there to look in.
    func missing(file: String, has: (String) -> Bool?) -> Missing? {
        let absent = imports().filter {
            let n = $0.lowercased()
            return !n.hasPrefix("api-ms-") && !n.hasPrefix("ext-ms-") && !(has(n) ?? !Self.isGames(n))
        }
        if let dll = absent.first(where: { !Self.isWindows($0) }) { return .beside(dll) }
        return starter(file, has) ?? absent.first.map { .inWindows($0) }
    }

    /// Windows' own files, or ones its setups put there, that the engine may lack; the last kind is for programmers' PCs.
    private static func isWindows(_ dll: String) -> Bool {
        dll.range(of: #"^(mfc\d+\w*|msvbvm\d+|quartz|ksuser|amstream|avicap32|mfplay|mshtml|ieframe|odbc32|tapi32|lz32|newdev|"#
            + #"winscard|wmp|xlive|opencl|vulkan-1|ucrtbased|(msvc[pr]|vcruntime|vcomp|concrt)\d+\w*d)\."#,
                  options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Never Windows' own or the engine's: Unity's, NW.js' (RPG Maker), Electron's, LÖVE's and Steam's.
    private static func isGames(_ dll: String) -> Bool {
        ["unityplayer.dll", "nw_elf.dll", "ffmpeg.dll", "love.dll", "steam_api.dll", "steam_api64.dll"].contains(dll)
    }

    /// What an engine's starter looks for on its own. A program that has it all inside must come out as nil.
    private func starter(_ file: String, _ has: (String) -> Bool?) -> Missing? {
        let name = (file as NSString).deletingPathExtension
        func need(_ names: String..., show: String? = nil) -> Missing? {
            names.contains { has($0.lowercased()) == true } ? nil : .beside(show ?? names[0])
        }
        if innoData == 0 { return need(name + "-1.bin") }
        if sections.contains(where: { $0.name == "pck" }) { return pack == nil ? need(name + ".pck", file + ".pck") : nil }   // Godot
        // Unreal: names the real program, "Arena\Binaries\Win64\Arena-Win64-Shipping.exe"
        if let path = Self.name(resource(10, 201).map { Data(String(decoding: $0.utf16, as: UTF16.self).utf8) }),
           path.lowercased().hasSuffix(".exe") {
            let parts = path.split { "\\/".contains($0) }.map(String.init)
            return need(parts[0], show: parts.last)
        }
        if imports(delayed: true).contains(where: { $0.lowercased() == "librenpython.dll" }) { return need("lib") }     // Ren'Py
        // PyInstaller: a record at the end names its Python, which is in the archive behind the program or in a folder beside it.
        let record = Data([0x4D, 0x45, 0x49, 12, 11, 10, 11, 14])
        if let at = data.suffix(64 << 10).range(of: record, options: .backwards).map({ $0.lowerBound - data.startIndex }),
           let all = data.big(at + 8), let list = data.big(at + 12), let size = data.big(at + 16),
           let python = Self.name(data.part(at + 24, 64)) {
            guard let files = data.part(at + 88 - all + list, size), files.range(of: Data(python.utf8)) == nil else { return nil }
            return need(python, "_internal")
        }
        // launch4j, a .jar in an .exe: starts the Java in the folder it names, else an installed one. 102 to 104: what it says
        // when there is none.
        if (102...104).allSatisfy({ resource(10, $0) != nil }) {
            let folder = Self.name(resource(10, 1))?.split { "\\/;".contains($0) }.first { $0 != "." }
            guard let folder, !folder.contains(where: { "%:".contains($0) }) else { return .inWindows("javaw.exe") }
            return need(String(folder))
        }
        // A game in one file (its data behind the program, or packed in with Enigma Virtual Box) still has the starter's words.
        if data.count - end > 64 << 10 || sections.contains(where: { $0.name.hasPrefix(".enigma") }) { return nil }
        for (words, names) in Self.words where find(words) != nil {
            let names = names.map { $0.replacingOccurrences(of: "*", with: name) }
            return names.contains { has($0.lowercased()) == true } ? nil : .beside(names[0])
        }
        // .NET 5 and later. The number before this mark says where its files are when they are all in the program.
        if let at = find(Self.dotNet), data.u32(at - 8) == 0, data.u32(at - 4) == 0 {
            return need(name + ".dll") ?? (has("hostfxr.dll") == true ? nil : .inWindows("hostfxr.dll"))    // the last: .NET itself
        }
        return nil
    }
    private static func wide(_ s: String) -> Data { s.utf16.reduce(into: Data()) { $0 += [UInt8($1 & 0xFF), UInt8($1 >> 8)] } }
    private static let words: [(Data, needs: [String])] = [                 // "*": the program's own name
        (wide("data.win"), ["data.win"]),                                   // GameMaker
        (Data("folder next to the executable".utf8), ["*_Data"]),           // Unity before 2017.2; newer ones import UnityPlayer.dll
        (Data("RGSSGameMain".utf8), ["*.ini"]),                             // RPG Maker XP, VX, VX Ace
        (Data("game.projectc".utf8), ["game.projectc"]),                    // Defold
        (Data("jrePath".utf8), ["*.json", "config.json"]),                  // Java with packr
        (wide("bin\\jli.dll"), ["app"]),                                    // Java with jpackage
    ]
    private static let dotNet = Data([0x8B, 0x12, 0x02, 0xB9, 0x6A, 0x61, 0x20, 0x38, 0x72, 0x7B, 0x93, 0x02, 0x14, 0xD7, 0xA0, 0x32,
                                      0x13, 0xF5, 0xB9, 0xE6, 0xEF, 0xAE, 0x33, 0x18, 0xEE, 0x3B, 0x2D, 0xCE, 0x24, 0xB3, 0x6A, 0xAE])

    /// Where some words are in the program's own data; its code, its pictures and what is packed into it are left out.
    private func find(_ words: Data) -> Int? {
        var left = 32 << 20
        for s in sections where !s.code && s.name != ".rsrc" && left > 0 {
            guard let part = data.part(s.start, min(s.size, left, data.count - s.start)) else { continue }
            left -= part.count
            let at = part.withUnsafeBytes { all in words.withUnsafeBytes { w in all.baseAddress.flatMap { from in
                memmem(from, all.count, w.baseAddress!, w.count).map { from.distance(to: UnsafeRawPointer($0)) }
            } } }
            if let at { return s.start + at }
        }
        return nil
    }

    // MARK: Godot

    /// The Godot version a game was made with, 3 or 4, from its pack: inside the program, else the one beside it.
    static func godotMajor(program: Data, pack: Data?) -> Int? {
        let inside = (try? WindowsProgram(program))?.pack
        return [inside, pack].lazy.compactMap { $0 }.first { $0.u32(0) == godot }?.u32(8)
    }
    private static let godot = 0x4350_4447      // "GDPC"
    /// The start of the pack: in the "pck" section, up to 8 bytes in, or behind the program, with its size and the mark at the
    /// very end.
    private var pack: Data? {
        if let s = sections.first(where: { $0.name == "pck" }),
           let at = (s.start..<s.start + 8).first(where: { data.u32($0) == Self.godot }) { return data.part(at, 20) }
        let last = data.count - 12
        guard data.u32(last + 8) == Self.godot, let size = data.u32(last), data.u32(last - size) == Self.godot else { return nil }
        return data.part(last - size, 20)
    }

    // MARK: imports and resources

    /// A file's name as such tables hold it: up to a 0, plain ASCII, short enough to show.
    private static func name(_ d: Data?) -> String? {
        guard let text = d?.prefix(260).prefix(while: { $0 != 0 }), !text.isEmpty,
              text.allSatisfy({ 0x20...0x7E ~= $0 }) else { return nil }
        return String(decoding: text, as: UTF8.self)
    }

    private func offset(_ address: Int) -> Int? {
        sections.first { address >= $0.address && address - $0.address < $0.size }.map { $0.start + address - $0.address }
    }
    private func table(_ i: Int) -> Int? { tables.indices.contains(i) && tables[i] != 0 ? offset(tables[i]) : nil }

    /// The DLLs Windows loads before the program starts, or (delayed) the ones it loads when they are first used.
    private func imports(delayed: Bool = false) -> [String] {
        guard let at = table(delayed ? 13 : 1) else { return [] }
        let (size, field) = delayed ? (32, 4) : (20, 12)
        var names: [String] = []
        while names.count < 1000, let from = data.u32(at + names.count * size + field).flatMap(offset),
              let name = Self.name(data.dropFirst(from)) {
            names.append(name)
        }
        return names
    }

    /// One resource, or the first of its type. Three levels of the same table: type, id, language.
    private func resource(_ type: Int, _ id: Int? = nil) -> Data? {
        guard let root = table(2) else { return nil }
        func entry(_ at: Int, _ id: Int?) -> Int? {
            guard let named = data.u16(root + at + 12), let ids = data.u16(root + at + 14) else { return nil }
            let i = (0..<min(named + ids, 1024)).first { id == nil || data.u32(root + at + 16 + $0 * 8) == id }
            return i.flatMap { data.u32(root + at + 20 + $0 * 8) }
        }
        let table = 1 << 31         // set in the offset of a table
        guard let ids = entry(0, type), let languages = entry(ids ^ table, id), let leaf = entry(languages ^ table, nil),
              let at = data.u32(root + leaf).flatMap(offset), let size = data.u32(root + leaf + 4), size <= 16 << 20 else { return nil }
        return data.part(at, size)
    }

    /// The program's icon as a PNG: the first one, as Explorer shows it, in its largest picture. nil: none worth showing.
    /// A picture is a whole PNG or a bitmap, which ImageIO reads as an .ico of one entry.
    func icon() -> Data? {
        guard let group = resource(14), let count = group.u16(4) else { return nil }
        var found: [(side: Int, depth: Int, head: Data, picture: Data)] = []
        for e in (0..<min(count, 64)).map({ 6 + $0 * 14 }) {
            guard let entry = group.part(e, 8), let p = group.u16(e + 12).flatMap({ resource(3, $0) }) else { continue }
            // Size and depth from the picture: the group's own can be wrong (Alan Wake's PNG is 13 pixels wide there).
            if p.starts(with: [0x89, 0x50, 0x4E, 0x47]) { found.append((p.big(16) ?? 0, 32, Data(), p)); continue }
            let size = withUnsafeBytes(of: UInt32(p.count).littleEndian) { Data($0) }
            found.append((p.u32(4) ?? 0, p.u16(14) ?? 0, Data([0, 0, 1, 0, 1, 0]) + entry + size + [22, 0, 0, 0], p))
        }
        return found.sorted { ($0.side, $0.depth) > ($1.side, $1.depth) }.lazy
            .compactMap { f in autoreleasepool { Self.png(f.head + f.picture) } }.first
    }
    private static func png(_ file: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = facts[kCGImagePropertyPixelWidth] as? Int, let h = facts[kCGImagePropertyPixelHeight] as? Int,
              1...1024 ~= w, 1...1024 ~= h,                                 // before decoding: a small file can claim a huge picture
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              // Drawn into a plain 8-bit bitmap: written as they are, icons of 2 and 16 colours come out nearly see-through.
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Some old 32-bit bitmaps have an empty alpha channel: nothing to see.
        guard let px = c.data?.assumingMemoryBound(to: UInt8.self),
              stride(from: 3, to: w * h * 4, by: 4).contains(where: { px[$0] != 0 }), let flat = c.makeImage() else { return nil }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, flat, nil)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }

    /// A text of the version info ("ProductName"): the key in UTF-16, zeros up to a multiple of 4, the value.
    func version(_ key: String) -> String? {
        guard let info = resource(16), let k = info.range(of: Self.wide(key + "\0")) else { return nil }
        let at = (k.upperBound - info.startIndex + 3) & ~3
        let text = String(decoding: info.dropFirst(at).utf16, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

private extension Data {
    func part(_ at: Int, _ size: Int) -> Data? {
        at >= 0 && size >= 0 && at <= count - size ? self[startIndex + at..<startIndex + at + size] : nil
    }
    func u16(_ at: Int) -> Int? { part(at, 2).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } } }
    func u32(_ at: Int) -> Int? { part(at, 4).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } } }
    func big(_ at: Int) -> Int? { part(at, 4).map { $0.reduce(0) { $0 << 8 | Int($1) } } }
    var utf16: [UInt16] {       // up to a 0, 260 at most
        stride(from: 0, to: 520, by: 2).lazy.map { UInt16(u16($0) ?? 0) }.prefix { $0 != 0 }.map { $0 }
    }
}
