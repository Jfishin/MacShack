import SwiftUI
import UIKit
import ImageIO

// A Files window (the desktop's file browser, phase 1: looking only). Sidebar of places and Wine prefixes, back and
// forward, list and icon views, a path bar, and an inspector with a preview and Get Info. FilesModel.swift does the
// reading; this keeps only what the window shows, and lets go of it when the window closes or the desktop goes away
// (DesktopState keeps each window's FilesWindowState: a few URLs and choices).

enum FilesView: String { case list, icons }

struct FilesWindowState: Equatable {
    var history: FileHistory
    var view: FilesView = .list
    var sort: FileSort = .name
    var ascending = true
    var showHidden = false
    var inspector = false
    var title: String?   // the window's title: the folder's name ("MacShack", "Shared" at the roots), set as it's listed
}

extension FileRoots {
    // Where a new window starts: Home when there is a shared home, else MacShack's Documents.
    var start: URL {
        if let g = group, FileManager.default.fileExists(atPath: g.appendingPathComponent("Home").path) { return g.appendingPathComponent("Home") }
        return container.appendingPathComponent("Documents")
    }
}

struct FilesWindow: View {
    let id: Int
    let state: DesktopState
    // Plain values, not read from state.stack here: dragging any window changes the stack every frame, and a Files
    // window (thousands of rows) shouldn't redraw for that.
    let active: Bool
    let compact: Bool

    // A row of the list: zebra striping worked out with the sort, not per redraw.
    struct Row: Identifiable { let item: FileItem; let odd: Bool; var id: URL { item.url } }
    struct PathPart: Hashable { let title: String; let url: URL }

    @State private var items: [FileItem] = []
    @State private var shown: [Row] = []
    @State private var failed: String?
    @State private var loading = false
    @State private var selected: FileItem?
    @State private var reveal: String?   // Show Original: select this (a real path) once the folder is listed
    @State private var filter = ""
    @State private var places: [FilePlace] = []
    @State private var placeReals: [String: String] = [:]   // place id → real path, for the sidebar's highlight
    @State private var prefixes: [FilePlace] = []
    @State private var searching = true
    @State private var parts: [PathPart] = []   // the path bar, worked out once per folder
    @State private var folderReal = ""
    @State private var icons: [URL: UIImage] = [:]
    @FocusState private var filterFocused: Bool

    // This window's state in DesktopState (made on appear); writes go straight there.
    private var model: FilesWindowState {
        get { state.files[id] ?? FilesWindowState(history: FileHistory(current: state.fileRoots.start)) }
        nonmutating set { state.files[id] = newValue }
    }
    private var binding: Binding<FilesWindowState> { state.filesBinding(id) }
    private var selection: URL? { selected?.url }
    private var roots: FileRoots { state.fileRoots }
    private var folder: URL { model.history.current }
    @State private var width: CGFloat = 700
    // The sidebar needs room: without it (an iPhone, or a narrow window with the inspector open) places are a menu.
    private var sidebarShown: Bool { !compact && width >= (model.inspector ? 840 : 560) }
    private var inspectorBeside: Bool { model.inspector && !compact && width >= 600 }
    // Columns as the list has room: Date Modified first, then Kind.
    private var listWidth: CGFloat { width - (sidebarShown ? 191 : 0) - (inspectorBeside ? 261 : 0) }
    private var dateColumn: Bool { listWidth >= 400 }
    private var kindColumn: Bool { listWidth >= 560 }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarShown {
                sidebar.frame(width: 190)
                Divider()
            }
            VStack(spacing: 0) {
                toolbar
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                pathBar
            }
            if inspectorBeside {
                Divider()
                FilesInspector(item: selected, folder: folder, roots: roots, icon: selected.flatMap { icons[$0.url] }).frame(width: 260)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .trailing) {
            if model.inspector && !inspectorBeside {
                FilesInspector(item: selected, folder: folder, roots: roots, icon: selected.flatMap { icons[$0.url] })
                    .frame(width: 280).background(WindowChrome<EmptyView>.gray).shadow(radius: 12)
            }
        }
        .background { if active { keys } }
        .onAppear { if state.files[id] == nil { state.files[id] = model } }
        .task(id: ListKey(folder: folder, hidden: model.showHidden, away: away)) { await load() }
        .task(id: roots) { await findPlaces() }
        .task(id: SortKey(sort: model.sort, ascending: model.ascending, filter: filter)) {
            if !filter.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }   // typing: once it pauses
            await refresh()
        }
    }

    private struct SortKey: Equatable { let sort: FileSort; let ascending: Bool; let filter: String }

    private struct ListKey: Equatable { let folder: URL; let hidden: Bool; let away: Bool }
    private var away: Bool { roots.driveAway && roots.onDrive(folder) != nil }   // on the external drive, which is unplugged

    // MARK: reading

    // The folder's items, path bar and title, read off the main thread; a newer request (another folder, hidden files
    // toggled) cancels this one, and its result is dropped.
    private func load() async {
        loading = true
        let folder = folder, roots = roots, hidden = model.showHidden
        if away, let drive = roots.drive {   // not a word to it
            (items, shown, selected, failed, loading) = ([], [], nil, "The external drive isn't plugged in.", false)
            parts = [PathPart(title: drive.lastPathComponent, url: drive)]
            folderReal = folder == drive ? placeReals[places.first { $0.url == drive }?.id ?? ""] ?? "" : ""
            if model.title != drive.lastPathComponent { model.title = drive.lastPathComponent }
            return
        }
        let (result, path, real) = await Task.detached(priority: .userInitiated) {
            (Result { try FilesModel.list(folder, roots: roots, showHidden: hidden) },
             FilesModel.pathParts(folder, roots: roots).map { PathPart(title: $0.title, url: $0.url) },
             FilesModel.realPath(folder))
        }.value
        guard !Task.isCancelled else { return }
        loading = false
        parts = path
        folderReal = real
        if let title = path.last?.title, model.title != title { model.title = title }
        switch result {
        case .success(let list): items = list; failed = nil
        case .failure: items = []; failed = "MacShack can't read this folder."
        }
        await refresh()
        if let r = reveal {
            reveal = nil
            selected = await Task.detached(priority: .userInitiated) { [items] in items.first { FilesModel.realPath($0.url) == r } }.value
        }
    }

    // Filtered and sorted off the main thread (localizedStandardCompare over thousands of names).
    private func refresh() async {
        let f = filter.trimmingCharacters(in: .whitespaces), items = items, sort = model.sort, ascending = model.ascending
        let rows = await Task.detached(priority: .userInitiated) {
            let kept = f.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(f) }
            return FilesModel.sorted(kept, by: sort, ascending: ascending).enumerated().map { Row(item: $1, odd: $0 % 2 == 1) }
        }.value
        guard !Task.isCancelled else { return }
        shown = rows
    }

    // The sidebar: places at once, then the Wine prefixes (a search of the App Group).
    private func findPlaces() async {
        let roots = roots
        let (found, reals) = await Task.detached(priority: .userInitiated) {
            let p = FilesModel.places(roots)
            return (p, Dictionary(p.map { ($0.id, FilesModel.realPath($0.url)) }, uniquingKeysWith: { a, _ in a }))
        }.value
        places = found
        placeReals = reals
        guard let group = roots.group else { searching = false; return }
        let wine = await Task.detached(priority: .utility) { FilesModel.prefixes(in: group) }.value
        prefixes = wine
        for p in wine { placeReals[p.id] = FilesModel.realPath(p.url) }
        searching = false
    }

    private func appIcon(_ item: FileItem) async {
        guard icons[item.url] == nil else { return }
        let url = target(item)
        if let image = await Task.detached(priority: .utility, operation: { () -> UIImage? in
            guard let data = FilesModel.appIconData(url) else { return nil }
            return Self.thumbnail(data, side: 128)
        }).value {
            icons[item.url] = image
        }
    }

    nonisolated static func thumbnail(_ data: Data, side: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map { UIImage(cgImage: $0) }
    }

    // MARK: going places

    private func target(_ item: FileItem) -> URL {
        switch item.link {
        case .inside(let u), .outside(let u): u
        default: item.url
        }
    }

    private func go(_ url: URL) {
        guard url != folder else { return }
        model.history.go(to: url)
        reset()
    }

    private func reset() {
        selected = nil
        filter = ""
        items = []
        shown = []
    }

    private func open(_ item: FileItem) {
        if case .broken = item.link { selected = item; model.inspector = true; return }
        switch item.kind {
        case .folder, .app: go(target(item))
        default: selected = item; model.inspector = true
        }
    }

    private func openInNewWindow(_ url: URL) {
        withAnimation(.snappy(duration: 0.22)) { state.newWindow(.files, at: url) }
    }

    private func showOriginal(_ item: FileItem) {
        let t = target(item)
        go(t.deletingLastPathComponent())
        reveal = FilesModel.realPath(t)
    }

    private var enclosing: URL? { parts.count > 1 ? parts[parts.count - 2].url : nil }

    // MARK: sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                section("Favorites", places.filter { $0.section == .favorites })
                section("Locations", places.filter { $0.section == .locations })
                if searching || !prefixes.isEmpty {
                    HStack {
                        heading("Wine prefixes")
                        if searching { ProgressView().controlSize(.mini) }
                    }
                    ForEach(prefixes) { placeRow($0) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 10)
        }
        .background(Color.primary.opacity(0.035))
    }

    @ViewBuilder private func section(_ title: String, _ places: [FilePlace]) -> some View {
        if !places.isEmpty {
            heading(title)
            ForEach(places) { placeRow($0) }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
    }

    private func placeRow(_ place: FilePlace) -> some View {
        let here = placeReals[place.id] == folderReal, gone = roots.driveAway && place.url == roots.drive
        return Button { go(place.url) } label: {
            Label { Text(place.title) } icon: { if gone { Image(systemName: place.symbol).foregroundStyle(.yellow) } else { Image(systemName: place.symbol) } }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(here ? Color.primary.opacity(0.14) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .font(.callout)
        .accessibilityLabel(gone ? "\(place.title), not plugged in" : place.title)
        .contextMenu { Button("Open in New Window", systemImage: "macwindow.badge.plus") { openInNewWindow(place.url) } }
    }

    // MARK: toolbar and path bar

    private var toolbar: some View {
        HStack(spacing: 10) {
            if !sidebarShown {
                Menu {
                    ForEach(places + prefixes) { p in Button(p.title, systemImage: p.symbol) { go(p.url) } }
                } label: { Image(systemName: "sidebar.left") }
                .accessibilityLabel("Places")
            }
            Button { model.history.goBack(); reset() } label: { Image(systemName: "chevron.left") }
                .disabled(model.history.back.isEmpty).accessibilityLabel("Back")
            Button { model.history.goForward(); reset() } label: { Image(systemName: "chevron.right") }
                .disabled(model.history.forward.isEmpty).accessibilityLabel("Forward")
            Spacer(minLength: 4)
            Picker("View", selection: binding.view) {
                Image(systemName: "list.bullet").tag(FilesView.list)
                Image(systemName: "square.grid.2x2").tag(FilesView.icons)
            }
            .pickerStyle(.segmented).frame(width: 90).labelsHidden()
            Menu {
                Picker("Sort by", selection: binding.sort) {
                    Text("Name").tag(FileSort.name)
                    Text("Date Modified").tag(FileSort.date)
                    Text("Size").tag(FileSort.size)
                    Text("Kind").tag(FileSort.kind)
                }
                Toggle("Ascending", isOn: binding.ascending)
                Divider()
                Toggle("Show Hidden Files", isOn: binding.showHidden)
            } label: { Image(systemName: "arrow.up.arrow.down") }
            .accessibilityLabel("Sort and hidden files")
            Button { openInNewWindow(folder) } label: { Image(systemName: "macwindow.badge.plus") }.accessibilityLabel("New Window")
            Button { model.inspector.toggle() } label: { Image(systemName: model.inspector ? "info.circle.fill" : "info.circle") }
                .accessibilityLabel("Get Info")
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter", text: $filter).textFieldStyle(.plain).focused($filterFocused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 7))
            .frame(width: compact ? 110 : 150)
        }
        .buttonStyle(.plain)
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var pathBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                        if i > 0 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary) }
                        Button { go(part.url) } label: {
                            Label(part.title, systemImage: i == 0 ? (part.title == "/" ? "externaldrive" : "internaldrive") : "folder.fill")
                                .labelStyle(.titleAndIcon).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .defaultScrollAnchor(.trailing)
            if loading { ProgressView().controlSize(.mini) }
            Text(shown.count == 1 ? "1 item" : "\(shown.count) items").foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.caption)
        .padding(.leading, 12).padding(.trailing, 22)   // clear of the window's resize corner
        .frame(height: 26)
    }

    // MARK: content

    @ViewBuilder private var content: some View {
        if let failed {
            VStack(spacing: 8) {
                Image(systemName: away ? "externaldrive.badge.exclamationmark" : "lock.fill").font(.largeTitle).foregroundStyle(away ? Color.yellow : .secondary)
                Text(failed).font(.headline)
                Text(away ? "Plug it back in to see this folder." : folder.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding()
        } else if model.view == .list {
            listView
        } else {
            iconView
        }
    }

    private var listView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                header("Name", .name).frame(maxWidth: .infinity, alignment: .leading)
                if dateColumn { header("Date Modified", .date).frame(width: 150, alignment: .leading) }
                header("Size", .size).frame(width: 76, alignment: .trailing)
                if kindColumn { header("Kind", .kind).frame(width: 100, alignment: .leading) }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12).frame(height: 24)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { row in listRow(row.item, odd: row.odd) }
                }
            }
            .contentShape(.rect)
            .onTapGesture { selected = nil; filterFocused = false }
        }
    }

    private func header(_ title: String, _ sort: FileSort) -> some View {
        Button {
            if model.sort == sort { model.ascending.toggle() } else { model.sort = sort; model.ascending = sort == .name || sort == .kind }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if model.sort == sort { Image(systemName: model.ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(model.sort == sort ? .primary : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func listRow(_ item: FileItem, odd: Bool) -> some View {
        let isSelected = selection == item.url
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                FileIcon(item: item, image: icons[item.url], side: 18)
                Text(item.name).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if dateColumn {
                Text(item.modified.map { $0.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour().minute()) } ?? "--").lineLimit(1)
                    .frame(width: 150, alignment: .leading).foregroundStyle(isSelected ? .primary : .secondary)
            }
            Text(item.onDisk.map(Self.bytes) ?? "--").frame(width: 76, alignment: .trailing).monospacedDigit()
                .foregroundStyle(isSelected ? .primary : .secondary)
            if kindColumn {
                Text(Self.kindText(item)).lineLimit(1).frame(width: 100, alignment: .leading).foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(isSelected ? Color.accentColor.opacity(0.85) : odd ? Color.primary.opacity(0.03) : .clear)
        .opacity(isBroken(item) ? 0.5 : 1)
        .contentShape(.rect)
        .onTapGesture(count: 2) { open(item) }
        .onTapGesture { selected = item; filterFocused = false }
        .contextMenu { menu(item) }
        .task(id: item.url) { if item.kind == .app { await appIcon(item) } }
    }

    private var iconView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 10)], spacing: 14) {
                ForEach(shown) { row in
                    let item = row.item
                    let isSelected = selection == item.url
                    VStack(spacing: 4) {
                        FileIcon(item: item, image: icons[item.url], side: 52)
                            .padding(6)
                            .background(isSelected ? Color.primary.opacity(0.14) : .clear, in: .rect(cornerRadius: 8))
                        Text(item.name).font(.caption).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(isSelected ? Color.accentColor.opacity(0.85) : .clear, in: .rect(cornerRadius: 4))
                    }
                    .frame(width: 104)
                    .opacity(isBroken(item) ? 0.5 : 1)
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { open(item) }
                    .onTapGesture { selected = item; filterFocused = false }
                    .contextMenu { menu(item) }
                    .task(id: item.url) { if item.kind == .app { await appIcon(item) } }
                }
            }
            .padding(14)
        }
        .contentShape(.rect)
        .onTapGesture { selected = nil; filterFocused = false }
    }

    private func isBroken(_ item: FileItem) -> Bool { if case .broken = item.link { true } else { false } }

    @ViewBuilder private func menu(_ item: FileItem) -> some View {
        Button("Open", systemImage: "arrow.up.forward.app") { open(item) }
        if (item.kind == .folder || item.kind == .app) && !isBroken(item) {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { openInNewWindow(target(item)) }
        }
        if item.link != nil && !isBroken(item) {
            Button("Show Original", systemImage: "arrow.turn.up.right") { showOriginal(item) }
        }
        Button("Get Info", systemImage: "info.circle") { selected = item; model.inspector = true }
        if !isBroken(item), let kind = DeskPin.kind(of: target(item), item.kind, roots: roots) {
            let pinned = state.pin(at: target(item), kind) != nil
            Button(pinned ? "Remove from Desktop" : kind == .folder ? "Pin Folder to Desktop" : "Pin Game to Desktop",
                   systemImage: pinned ? "pin.slash" : "pin") { withAnimation(.snappy(duration: 0.2)) { state.togglePin(target(item), item.kind) } }
        }
        Divider()
        ShareLink(item: item.url) { Label("Share…", systemImage: "square.and.arrow.up") }
        Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.url.path }
    }

    // Only the front Files window answers: ⌘[ ⌘] back and forward, ⌘↑ the enclosing folder, ⌘I info, ⌘⇧. hidden
    // files, space or ⌘Y the preview (space only while the filter isn't being typed in).
    private var keys: some View {
        Group {
            Button("Back") { if model.history.goBack() { reset() } }.keyboardShortcut("[", modifiers: .command)
            Button("Forward") { if model.history.goForward() { reset() } }.keyboardShortcut("]", modifiers: .command)
            Button("Enclosing Folder") { if let up = enclosing { go(up) } }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("Get Info") { model.inspector.toggle() }.keyboardShortcut("i", modifiers: .command)
            Button("Show Hidden Files") { model.showHidden.toggle() }.keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Preview") { model.inspector.toggle() }.keyboardShortcut("y", modifiers: .command)
            if !filterFocused { Button("Preview") { model.inspector.toggle() }.keyboardShortcut(.space, modifiers: []) }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    // MARK: words

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    static func kindText(_ item: FileItem) -> String {
        switch item.link {
        case .broken: return "Alias (broken)"
        case .outside: return "Alias (outside)"
        case .inside: return "Alias"
        case nil: break
        }
        switch item.kind {
        case .folder: return "Folder"
        case .app: return "Application"
        case .picture: return "Image"
        case .plist: return "Property List"
        case .text: return "Text"
        case .other:
            let ext = (item.name as NSString).pathExtension
            return ext.isEmpty ? "Document" : "\(ext.uppercased()) file"
        }
    }
}

// An item's icon: an app's own, else a symbol for its kind; an alias gets the arrow badge.
struct FileIcon: View {
    let item: FileItem
    let image: UIImage?
    let side: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: Self.symbol(item.kind)).resizable().scaledToFit()
                    .foregroundStyle(Self.color(item.kind)).padding(side * 0.06)
            }
            if item.link != nil {
                Image(systemName: "arrow.up.right.square.fill").resizable().scaledToFit()
                    .frame(width: max(side * 0.42, 9))
                    .foregroundStyle(.white, Self.linkColor(item.link))
            }
        }
        .frame(width: side, height: side)
    }

    static func symbol(_ kind: FileKind) -> String {
        switch kind {
        case .folder: "folder.fill"
        case .app: "app.dashed"
        case .picture: "photo"
        case .text: "doc.text"
        case .plist: "list.bullet.rectangle"
        case .other: "doc"
        }
    }
    static func color(_ kind: FileKind) -> Color {
        switch kind {
        case .folder: Color(red: 0.36, green: 0.68, blue: 1)
        case .app: .white
        case .picture: Color(red: 0.98, green: 0.72, blue: 0.3)
        default: Color(white: 0.85)
        }
    }
    static func linkColor(_ link: FileLink?) -> Color {
        switch link {
        case .outside: .orange
        case .broken: .red
        default: Color(white: 0.3)
        }
    }
}

// The right-hand panel: a preview of the selected file (or the folder's icon) and its facts.
struct FilesInspector: View {
    let item: FileItem?
    let folder: URL
    let roots: FileRoots
    let icon: UIImage?

    @State private var preview: FilePreview = .none
    @State private var picture: UIImage?
    @State private var size: (onDisk: Int64, bytes: Int64)?
    @State private var sizing = false
    @State private var created: Date?
    @State private var fileBytes: Int?
    @State private var folderName = ""
    @State private var whereText = ""
    @State private var measuring: URL?   // Calculate: the URL being added up (its task ends when the selection moves)

    private var url: URL { item?.url ?? folder }
    private var name: String { item?.name ?? folderName }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                top.frame(maxWidth: .infinity)
                Text(name).font(.headline).lineLimit(3).textSelection(.enabled)
                facts
                HStack {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button { UIPasteboard.general.string = url.path } label: { Label("Copy Path", systemImage: "doc.on.doc") }
                }
                .font(.callout)
                .buttonStyle(.bordered)
            }
            .padding(14)
        }
        .background(Color.primary.opacity(0.035))
        .task(id: url) { await read() }
        .task(id: measuring) { await measure() }
    }

    @ViewBuilder private var top: some View {
        if let picture {
            Image(uiImage: picture).resizable().scaledToFit().frame(maxHeight: 200).clipShape(.rect(cornerRadius: 6))
        } else if case .text(let text, let truncated) = preview {
            VStack(alignment: .leading, spacing: 4) {
                ScrollView([.vertical, .horizontal]) {
                    Text(text).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                        .padding(8).frame(minWidth: 230, minHeight: 260, alignment: .topLeading)
                }
                .frame(height: 260)
                .background(Color.black.opacity(0.35), in: .rect(cornerRadius: 6))
                if truncated { Text("The first 64 KB").font(.caption2).foregroundStyle(.secondary) }
            }
        } else if let item {
            FileIcon(item: item, image: icon, side: 96)
        } else {
            Image(systemName: "folder.fill").resizable().scaledToFit().frame(width: 96).foregroundStyle(FileIcon.color(.folder))
        }
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
            row("Kind", item.map(FilesWindow.kindText) ?? "Folder")
            GridRow {
                Text("Size").foregroundStyle(.secondary)
                if let size {
                    Text("\(FilesWindow.bytes(size.onDisk)) on disk (\(size.bytes.formatted()) bytes)")
                } else if let onDisk = item?.onDisk {
                    Text("\(FilesWindow.bytes(onDisk)) on disk" + (fileBytes.map { " (\($0.formatted()) bytes)" } ?? ""))
                } else if sizing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Calculate") { measuring = url }.buttonStyle(.borderless)
                }
            }
            if let m = item?.modified { row("Modified", m.formatted(date: .abbreviated, time: .shortened)) }
            if let created { row("Created", created.formatted(date: .abbreviated, time: .shortened)) }
            row("Where", whereText)
            switch item?.link {
            case .inside(let t): row("Original", t.path)
            case .outside(let t): row("Original", "\(t.path) (outside MacShack's folders)")
            case .broken(let d): row("Original", "\(d) (missing)")
            case nil: EmptyView()
            }
        }
        .font(.caption)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    // Everything shown for the selection, worked out once; when the selection moves this task is cancelled and what it
    // was still reading is dropped (a big picture or a slow folder never lands under another name).
    private func read() async {
        preview = .none; picture = nil; size = nil; sizing = false; measuring = nil
        let url = url, folder = folder, roots = roots
        let isFile = item.map { $0.kind != .folder && $0.kind != .app } ?? false
        let facts = await Task.detached(priority: .userInitiated) {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey, .isRegularFileKey])
            return (values?.creationDate, values?.fileSize, values?.isRegularFile == true,
                    FilesModel.pathParts(url.deletingLastPathComponent(), roots: roots).map(\.title).joined(separator: " ▸ "),
                    FilesModel.pathParts(folder, roots: roots).last?.title ?? folder.lastPathComponent)
        }.value
        guard !Task.isCancelled else { return }
        created = facts.0
        fileBytes = isFile ? facts.1 : nil
        whereText = facts.3
        folderName = facts.4
        guard isFile, facts.2 else { return }
        let p = await Task.detached(priority: .userInitiated) { FilesModel.preview(url, cap: 65_536) }.value
        guard !Task.isCancelled else { return }
        if case .picture(let u) = p {
            let image = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: u)).flatMap { FilesWindow.thumbnail($0, side: 540) } }.value
            guard !Task.isCancelled else { return }
            picture = image
        } else {
            preview = p
        }
    }

    private func measure() async {
        guard let target = measuring else { return }
        sizing = true
        let s = await Task.detached(priority: .userInitiated) { FilesModel.diskSize(target) }.value
        guard !Task.isCancelled, target == url else { return }
        size = s
        sizing = false
    }
}
