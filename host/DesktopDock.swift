import SwiftUI
import UIKit
import PhotosUI

// The desktop's dock: Liquid Glass (clear unless Desktop & Dock says frosted), MacShack's own icons for Steam, Heroic,
// Local Games and Settings, a divider, then Classic. A dot marks an open window; a ring marks the controller's
// highlight. Also the Desktop & Dock settings, which need nothing but ShellSettings.

struct DockView: View {
    @Environment(ShellSettings.self) private var shell
    @Environment(PadNav.self) private var pad
    let state: DesktopState
    let size: CGFloat
    let tap: (DeskApp) -> Void
    @State private var icons: [DeskApp: YourIcon] = [:]   // yours (DockIcon), read while the dock is drawn

    var body: some View {
        let edge = shell.dockEdge
        let layout = edge == .bottom ? AnyLayout(HStackLayout(spacing: size * 0.2)) : AnyLayout(VStackLayout(spacing: size * 0.2))
        layout {
            ForEach(Array(DeskApp.allCases.enumerated()), id: \.element) { i, app in
                if app == .classic {
                    Capsule().fill(.white.opacity(0.25))
                        .frame(width: edge == .bottom ? 1 : size * 0.7, height: edge == .bottom ? size * 0.7 : 1)
                }
                Button { tap(app) } label: {
                    AppIcon(app, size: size, custom: icons[app])
                        .overlay { if pad.active && state.stack.front == nil && state.pinFocus == nil && (state.dockFocus ?? 0) == i { focusRing } }
                        .overlay(alignment: dotAlignment(edge)) { if state.stack.windows.contains(where: { $0.app == app }) { dot(edge) } }
                }
                .buttonStyle(DockPress())
                .hoverEffect(.highlight)
                .accessibilityLabel(app == .classic ? "Classic screen" : app.title)
            }
        }
        .padding(size * 0.16)
        .glassEffect(shell.dockClear ? .clear.interactive() : .regular.interactive(),
                     in: .rect(cornerRadius: size * 0.42, style: .continuous))
        .environment(\.colorScheme, .dark)
        .task(id: shell.iconStamp) { icons = await DockIcon.images() }
    }

    private var focusRing: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(.white, lineWidth: 2.5).padding(-4)
    }

    private func dotAlignment(_ edge: DockEdge) -> Alignment {
        switch edge { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    private func dot(_ edge: DockEdge) -> some View {
        let o = size * 0.16 - 1
        return Circle().fill(.white.opacity(0.85)).frame(width: 4, height: 4)
            .offset(x: edge == .left ? -o : edge == .right ? o : 0, y: edge == .bottom ? o : 0)
    }
}

// Where a hidden dock went: a small handle in the margin beside the windows. A tap, or a push inwards, shows the dock.
struct DockHandle: View {
    let edge: DockEdge
    var onWindow = false   // over a full-screen window, light or dark, not the picture
    let show: () -> Void

    var body: some View {
        let flat = edge == .bottom
        Capsule().fill(onWindow ? Color.primary.opacity(0.35) : .white.opacity(0.75))
            .shadow(color: .black.opacity(onWindow ? 0 : 0.5), radius: 2)
            .frame(width: flat ? 54 : 5, height: flat ? 5 : 54)
            .padding(flat ? .horizontal : .vertical, 30)
            .padding(edge == .bottom ? .top : edge == .left ? .trailing : .leading, 14)
            .contentShape(.rect)
            .onTapGesture(perform: show)
            .gesture(DragGesture(minimumDistance: 6).onEnded { _ in show() })
            .accessibilityElement().accessibilityLabel("Show Dock").accessibilityAddTraits(.isButton).accessibilityAction { show() }
    }
}

struct DockPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .brightness(configuration.isPressed ? -0.15 : 0)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

// One of your dock icons: shaped draws as it is (a Mac icon); otherwise in MacShack's rounded square.
struct YourIcon {
    let image: UIImage
    let shaped: Bool
}

extension DockIcon {
    // Yours, decoded off the main thread.
    static func images() async -> [DeskApp: YourIcon] {
        await Task.detached(priority: .userInitiated) {
            var found: [DeskApp: YourIcon] = [:]
            for app in DeskApp.allCases where exists(app) {
                if let image = UIImage(contentsOfFile: url(app).path)?.preparingForDisplay() {
                    found[app] = YourIcon(image: image, shaped: shaped(app))
                }
            }
            return found
        }.value
    }
}

// Original icons in each piece's colors: not Valve's, Heroic's or Apple's artwork. custom: one of yours (DockIcon): a photo
// in the same rounded square, a Mac icon in its own shape.
struct AppIcon: View {
    let app: DeskApp
    let size: CGFloat
    var custom: YourIcon?

    init(_ app: DeskApp, size: CGFloat, custom: YourIcon? = nil) {
        self.app = app
        self.size = size
        self.custom = custom
    }

    var body: some View {
        if let custom, custom.shaped {
            Image(uiImage: custom.image).resizable().scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.3), radius: size * 0.06, y: size * 0.03)
        } else {
            squared
        }
    }

    private var squared: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        return ZStack {
            if let custom {
                Color.black
                Image(uiImage: custom.image).resizable().scaledToFill()
            } else {
                shape.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                glyph
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.75) }
        .shadow(color: .black.opacity(0.3), radius: size * 0.06, y: size * 0.03)
    }

    private var colors: [Color] {
        switch app {
        case .steam: [Color(rgb: 0x2a475e), Color(rgb: 0x111821)]   // Steam's slate and night blue
        case .heroic: [Color(rgb: 0x23262e), Color(rgb: 0x0a0b0e)]   // black, for Heroic's light blue
        case .games: [Color(rgb: 0x3ddc84), Color(rgb: 0x0f8f73)]
        case .files: [Color(rgb: 0x5ab8ff), Color(rgb: 0x1b5fc9)]
        case .settings: [Color(rgb: 0xeef0f3), Color(rgb: 0x9ea3ab)]
        case .classic: [Color(rgb: 0x1f2c3c), Color(rgb: 0x0f141b)]
        }
    }

    private func letter(_ text: String, _ fill: [Color]) -> some View {
        Text(text).font(.system(size: size * 0.6, weight: .black, design: .rounded))
            .foregroundStyle(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.35), radius: size * 0.03, y: size * 0.02)
    }

    @ViewBuilder private var glyph: some View {
        switch app {
        case .steam:   // an S in Steam's blues
            letter("S", [Color(rgb: 0xa8dcff), Color(rgb: 0x1a9fff)])
        case .heroic:   // an H in Heroic's light blue
            letter("H", [Color(rgb: 0xb5e6ff), Color(rgb: 0x5cc4f5)])
        case .games:   // the logo door's 3×3 grid
            Grid(horizontalSpacing: size * 0.06, verticalSpacing: size * 0.06) {
                ForEach(0..<3, id: \.self) { _ in
                    GridRow {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: size * 0.04).fill(.white).frame(width: size * 0.15, height: size * 0.15)
                        }
                    }
                }
            }
        case .files:   // a white folder with a tab of the shack's door lines
            ZStack {
                Image(systemName: "folder.fill").font(.system(size: size * 0.56)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: size * 0.03, y: size * 0.02)
                VStack(spacing: size * 0.045) {
                    ForEach(0..<2, id: \.self) { _ in Capsule().fill(Color(rgb: 0x2f7fe0).opacity(0.55)).frame(width: size * 0.3, height: size * 0.045) }
                }
                .offset(y: size * 0.05)
            }
        case .settings:   // a dark gear on silver
            ZStack {
                Image(systemName: "gearshape.fill").font(.system(size: size * 0.62)).foregroundStyle(Color(rgb: 0x4a4e55))
                Circle().fill(LinearGradient(colors: [Color(rgb: 0xd8dbe0), Color(rgb: 0xa5aab2)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.22)
            }
        case .classic:   // the start screen's four buttons in miniature
            VStack(spacing: size * 0.07) {
                HStack(spacing: size * 0.06) { Capsule().fill(Color.steamBlue); Capsule().fill(Color.heroicViolet) }
                    .frame(height: size * 0.14)
                HStack(spacing: size * 0.06) {
                    Capsule().fill(Color(rgb: 0x3d6a8c))
                    Circle().fill(Color(rgb: 0x4c6f8c)).frame(width: size * 0.14)
                }
                .frame(height: size * 0.14)
            }
            .padding(.horizontal, size * 0.14)
        }
    }
}

// Settings > Desktop & Dock: sections for a Form.
struct DesktopDockPane: View {
    @Environment(ShellSettings.self) private var shell

    var body: some View {
        @Bindable var shell = shell
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        Section("Dock") {
            LabeledContent("Size") {
                Slider(value: Binding { shell.iconSize(compact: phone) } set: { shell.dockSize = $0 }, in: ShellSettings.dockSizes)
                    .frame(maxWidth: 240)
            }
            LabeledContent("Position") {
                Picker("Position", selection: $shell.dockEdge) {
                    Text("Left").tag(DockEdge.left)
                    Text("Bottom").tag(DockEdge.bottom)
                    Text("Right").tag(DockEdge.right)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            }
            LabeledContent("Glass") {
                Picker("Glass", selection: $shell.dockClear) {
                    Text("Clear").tag(true)
                    Text("Frosted").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            }
            Toggle(isOn: $shell.dockHides) {
                Text("Hide while a window is open")
                Text("Windows get its space. Tap the small handle at its edge to bring it back.")
            }
        }
        Section {
            LabeledContent("Placement") {
                Picker("Placement", selection: $shell.pinsFree) {
                    Text("Grid").tag(false)
                    Text("Free").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            }
        } header: { Text("Pins") } footer: {
            Text("Hold a pin on the desktop and choose Move Pin. Each placement keeps its own arrangement.")
        }
        Section("Menu bar") {
            LabeledContent("Size") { Slider(value: $shell.menuScale, in: ShellSettings.menuScales).frame(maxWidth: 240) }
            Toggle("Show menu bar background", isOn: $shell.menuBackground)
        }
        Section("Start") {
            Picker("When MacShack opens", selection: $shell.startIn) {
                Text("Desktop").tag(StartChoice.desktop)
                Text("Classic screen").tag(StartChoice.classic)
                Text("Last used").tag(StartChoice.last)
            }
        }
        PicturePickerSection()
        DockIconsSection()
    }
}

// Each dock icon: MacShack's, or one of yours from Photos or Files (cropped square from the middle: DockIcon).
struct DockIconsSection: View {
    @Environment(ShellSettings.self) private var shell
    @State private var icons: [DeskApp: YourIcon] = [:]
    @State private var photosFor: DeskApp?
    @State private var target: DeskApp?   // the icon a Photos or Files pick is for (each sheet's own state clears as it closes, before the pick arrives)
    @State private var filesFor: DeskApp?
    @State private var pick: PhotosPickerItem?
    @State private var working: DeskApp?
    @State private var failed: String?

    var body: some View {
        Section {
            ForEach(DeskApp.allCases) { app in
                HStack(spacing: 12) {
                    AppIcon(app, size: 36, custom: icons[app])
                    Text(app == .classic ? "Classic screen" : app.title)
                    Spacer()
                    if working == app { ProgressView() }
                    Menu {
                        Button { target = app; photosFor = app } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                        Button { target = app; filesFor = app } label: { Label("Files", systemImage: "folder") }
                        if icons[app] != nil {
                            Button { reset(app) } label: { Label("Use MacShack's", systemImage: "arrow.uturn.backward") }
                        }
                    } label: {
                        Text("Change").padding(.vertical, 6).padding(.horizontal, 4).contentShape(.rect)
                    }
                    .disabled(working != nil)
                    .accessibilityLabel("Change the \(app.title) icon")
                    // Here, not on the menu or the section: from those the Photos sheet closed again at once.
                    .photosPicker(isPresented: Binding { photosFor == app } set: { if !$0, photosFor == app { photosFor = nil } },
                                  selection: $pick, matching: .images)
                }
                .paneRow()
            }
        } header: { Text("Dock icons") } footer: {
            Text(failed ?? "Your own from Photos or Files. A photo is cut square from the middle; a Mac icon (.icns, or a see-through PNG, like macosicons.com's) keeps its own shape.")
        }
        .fileImporter(isPresented: Binding { filesFor != nil } set: { if !$0 { filesFor = nil } }, allowedContentTypes: [.image]) { result in
            guard let app = target, case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            use(data, for: app)
        }
        .onChange(of: pick) { _, item in
            guard let item, let app = target else { return }
            pick = nil
            working = app
            Task { use(try? await item.loadTransferable(type: Data.self), for: app) }
        }
        .task(id: shell.iconStamp) { icons = await DockIcon.images() }
    }

    private func use(_ data: Data?, for app: DeskApp) {
        working = app
        Task {
            let saved = await Task.detached(priority: .userInitiated) { data.map { DockIcon.save($0, for: app) } ?? false }.value
            working = nil
            failed = saved ? nil : "That picture couldn't be read. Try another, or save it to Photos first."
            if saved { shell.iconStamp += 1 }
        }
    }

    private func reset(_ app: DeskApp) {
        DockIcon.remove(app)
        shell.iconStamp += 1
    }
}

// The stock pictures in one row; below, + (Photos or Files) and then your own, newest first. Each of yours is shrunk and
// saved once (DesktopPicture); only small thumbnails are read, and only while this pane is open.
struct PicturePickerSection: View {
    @Environment(ShellSettings.self) private var shell
    @State private var yours: [(name: String, thumb: UIImage)] = []
    @State private var photos = false
    @State private var files = false
    @State private var working = false
    @State private var pick: PhotosPickerItem?
    @State private var failed: String?

    var body: some View {
        // A chosen picture that is gone (removed elsewhere): the desktop shows the stock one, and so does this.
        let ownShown = shell.ownPicture.map { FileManager.default.fileExists(atPath: DesktopPicture.folder.appendingPathComponent($0).path) } ?? false
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(DeskPicture.allCases) { p in
                        tile(p.title, chosen: !ownShown && shell.picture == p) { Wallpaper(picture: p) } choose: {
                            shell.picture = p; shell.ownPicture = nil
                        }
                    }
                }
                .padding(.vertical, 4).padding(.horizontal, 2)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    Menu {
                        Button { photos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                        Button { files = true } label: { Label("Files", systemImage: "folder") }
                    } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08)).frame(width: 112, height: 74)
                                .overlay { working ? AnyView(ProgressView()) : AnyView(Image(systemName: "plus").font(.system(size: 22, weight: .medium))) }
                                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
                            Text("Add…").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain).disabled(working).accessibilityLabel("Add your own picture")
                    // Here, not on the menu or the section: from those the Photos sheet closed again at once.
                    .photosPicker(isPresented: $photos, selection: $pick, matching: .images)
                    ForEach(yours, id: \.name) { item in
                        tile("Yours", chosen: shell.ownPicture == item.name) {
                            Image(uiImage: item.thumb).resizable().scaledToFill()
                        } choose: { shell.ownPicture = item.name }
                        .overlay(alignment: .topTrailing) {
                            Button { remove(item.name) } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 20)).symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6)).frame(width: 34, height: 34).contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove this picture").offset(x: 8, y: -8)
                        }
                    }
                }
                .padding(.vertical, 10).padding(.horizontal, 2)
            }
        } header: { Text("Desktop picture") } footer: {
            Text(failed ?? "Add your own from Photos or Files. MacShack keeps a copy sized for this screen.")
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            use(data)
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            pick = nil
            working = true
            Task { use(try? await item.loadTransferable(type: Data.self)) }
        }
        .task(id: shell.pictureStamp) { yours = await Self.thumbnails() }
    }

    private func tile<Art: View>(_ title: String, chosen: Bool, @ViewBuilder art: () -> Art, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                art().frame(width: 112, height: 74).clipShape(.rect(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(chosen ? Color.accentColor : .white.opacity(0.12), lineWidth: chosen ? 3 : 1)
                    }
                Text(title).font(.caption).foregroundStyle(chosen ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // Shrunk and saved off the main thread (a big photo takes a moment), then chosen.
    private func use(_ data: Data?) {
        working = true
        Task {
            let name = await Task.detached(priority: .userInitiated) { data.flatMap { DesktopPicture.add($0) } }.value
            working = false
            if let name {
                failed = nil
                shell.ownPicture = name
                shell.pictureStamp += 1
            } else {
                failed = "That picture couldn't be read. Try another, or save it to Photos first."
            }
        }
    }

    private func remove(_ name: String) {
        DesktopPicture.remove(name)
        if shell.ownPicture == name { shell.ownPicture = nil }
        shell.pictureStamp += 1
    }

    private static func thumbnails() async -> [(name: String, thumb: UIImage)] {
        await Task.detached(priority: .utility) {
            DesktopPicture.all().compactMap { name in
                let url = DesktopPicture.folder.appendingPathComponent(name)
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                               kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary)
                else { return nil }
                return (name, UIImage(cgImage: cg))
            }
        }.value
    }
}
