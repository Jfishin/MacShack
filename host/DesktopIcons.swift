import SwiftUI
import UIKit

// The desktop's pinned games and folders, on the picture and under the windows (DesktopPins.swift). Two taps open one: a
// Steam game with silent Steam, a Local Games game in MacShack Play, a folder in Files.
struct DesktopIcons: View {
    @Environment(PadNav.self) private var pad
    @Environment(ShellSettings.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var still
    let state: DesktopState
    let work: CGRect
    let compact: Bool
    let open: (DeskPin) -> Void
    @State private var pictures: [String: UIImage] = [:]
    @State private var marked: String?   // tapped once
    @State private var drag: (id: String, at: CGPoint)?   // a pin under the finger: its center
    @GestureState private var dragging = false   // off when the drag ends, also one the system cut short

    var body: some View {
        let points = state.pins.points(work: work, compact: compact, free: shell.pinsFree)
        ZStack(alignment: .topLeading) {
            if state.moving != nil {
                Color.black.opacity(0.25).contentShape(.rect).onTapGesture { finish() }
                if !shell.pinsFree { slots }
            } else if marked != nil {
                Color.clear.contentShape(.rect).onTapGesture { marked = nil }
            }
            ForEach(Array(zip(state.pins.all, points).enumerated()), id: \.element.0.id) { i, at in
                if state.moving != nil { loose(at.0, at.1) } else { fixed(i, at.0).position(at.1) }
            }
            if state.moving != nil { hint }
        }
        .task(id: state.pins.all.map(\.id) + ["\(state.scans)"]) { await load() }
        .onChange(of: dragging) { _, on in if !on && drag != nil { withAnimation(.snappy(duration: 0.2)) { drag = nil } } }
        .onChange(of: state.moving) { _, id in if id == nil { drag = nil } }
        .onDisappear { state.moving = nil }
    }

    private func finish() { withAnimation(.snappy(duration: 0.2)) { state.moving = nil } }

    // MARK: moving

    // Every pin can be dragged while one moves; the one last touched jiggles.
    private func loose(_ pin: DeskPin, _ home: CGPoint) -> some View {
        let cell = PinLayout.cell(compact: compact), held = drag?.id == pin.id
        return icon(pin, focused: false)
            .frame(width: cell.width, height: cell.height, alignment: .top)
            .phaseAnimator(state.moving == pin.id && !held && !still ? [-2.5, 2.5] : [0]) { $0.rotationEffect(.degrees($1)) } animation: { _ in .easeInOut(duration: 0.12) }
            .scaleEffect(held ? 1.1 : 1)
            .opacity(state.moving == pin.id ? 1 : 0.75)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("desk"))
                .onChanged { g in
                    state.moving = pin.id
                    drag = (pin.id, CGPoint(x: home.x + g.translation.width, y: home.y + g.translation.height))
                }
                .updating($dragging) { _, on, _ in on = true }
                .onEnded { g in
                    let to = CGPoint(x: home.x + g.translation.width, y: home.y + g.translation.height)
                    withAnimation(.snappy(duration: 0.2)) {
                        drag = nil
                        state.pins.move(pin.id, to: to, work: work, compact: compact, free: shell.pinsFree)   // onto another: back to its place
                    }
                })
            .onTapGesture { state.moving = pin.id }
            .position(held ? drag!.at : home)
            .zIndex(held ? 1 : 0)
    }

    // The grid's empty cells; the one the pin would land on is lit.
    private var slots: some View {
        let cell = PinLayout.cell(compact: compact), taken = state.pins.cells(work: work, compact: compact)
        let others = Set(taken.filter { $0.key != state.moving }.values)
        let target = drag.map { PinLayout.at($0.at, work: work, compact: compact) } ?? state.moving.flatMap { taken[$0] }
        return ForEach(PinLayout.all(work, compact: compact).filter { !others.contains($0) }, id: \.self) { c in
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            shape.fill(.white.opacity(c == target ? 0.22 : 0.05))
                .overlay { shape.strokeBorder(.white.opacity(c == target ? 0.9 : 0.3), lineWidth: c == target ? 2 : 1) }
                .frame(width: cell.width - 4, height: cell.height - 2)
                .position(PinLayout.center(c, work: work, compact: compact))
        }
        .allowsHitTesting(false)
    }

    // In the menu bar's empty middle, so it covers no cell.
    private var hint: some View {
        HStack(spacing: 10) {
            Text(shell.pinsFree ? "Drag it anywhere" : "Drag it to an empty spot").font(.system(size: 12, weight: .medium)).lineLimit(1)
            Button(action: finish) {
                Text("Done").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 3)
                    .background(.blue, in: .capsule).foregroundStyle(.white)
                    .padding(6).contentShape(.rect)   // easier to hit than it looks
            }
            .buttonStyle(.plain).padding(-6)
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 3)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: work.width * 0.5)
        .position(x: work.midX, y: (work.minY - 4) / 2)
        .zIndex(2)
    }

    // MARK: at rest

    private func fixed(_ i: Int, _ pin: DeskPin) -> some View {
        let cell = PinLayout.cell(compact: compact)
        // One tap only marks it, two open it: a touch in passing starts no game.
        return icon(pin, focused: pad.active && state.stack.front == nil && state.pinFocus == i)
            .background(.white.opacity(marked == pin.id ? 0.2 : 0), in: .rect(cornerRadius: 10))
            .onTapGesture(count: 2) { marked = nil; open(pin) }
            .simultaneousGesture(TapGesture().onEnded { marked = pin.id })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(pin) }
            .hoverEffect(.highlight)
            .contextMenu {
                Button(pin.kind == .folder ? "Open" : "Play", systemImage: pin.kind == .folder ? "folder" : "play.fill") { open(pin) }
                if pin.kind != .folder { Button("Show in Files", systemImage: "folder") { show(pin) } }
                Button("Move Pin", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
                    withAnimation(.snappy(duration: 0.2)) { state.moving = pin.id }
                }
                Divider()
                Button("Remove from Desktop", systemImage: "pin.slash") { withAnimation(.snappy(duration: 0.2)) { state.pins.remove(pin) } }
            }
            .frame(width: cell.width, height: cell.height, alignment: .top)   // icons line up whatever their names take
    }

    private func icon(_ pin: DeskPin, focused: Bool) -> some View {
        let side: CGFloat = compact ? 44 : 62
        let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
        return VStack(spacing: 5) {
            Group {
                if let image = pictures[pin.id] {
                    // Steam's art is a poster: cropped to the icon's square. A Mac app's icon keeps its own shape.
                    if image.size.width == image.size.height { Image(uiImage: image).resizable().scaledToFit() }
                    else { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipShape(shape) }
                } else if pin.kind == .folder {
                    Image(systemName: "folder.fill").resizable().scaledToFit().foregroundStyle(FileIcon.color(.folder)).padding(side * 0.06)
                } else {
                    shape.fill(LinearGradient(colors: [Color(rgb: 0x2a475e), Color(rgb: 0x111821)], startPoint: .top, endPoint: .bottom))
                        .overlay { Image(systemName: "gamecontroller.fill").font(.system(size: side * 0.42)).foregroundStyle(.white) }
                }
            }
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .overlay(alignment: .topTrailing) { if state.isAway(pin) { DriveAwayBadge().offset(x: 5, y: -5) } }
            .overlay { if focused { shape.strokeBorder(.white, lineWidth: 2.5).padding(-4) } }
            Text(pin.title).font(.system(size: compact ? 11 : 12.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 2, y: 1)
        }
        .padding(4)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.isAway(pin) ? "\(pin.title), external drive not plugged in" : pin.title)
    }

    private func show(_ pin: DeskPin) {
        guard let folder = pin.url(state.fileRoots)?.deletingLastPathComponent() else { return }
        withAnimation(.snappy(duration: 0.22)) { state.newWindow(.files, at: folder) }
    }

    // Steam's art stays as it is; a game of Local Games has another picture with other files or another program.
    private func load() async {
        let pins = state.pins.all, roots = state.fileRoots
        for pin in pins where pin.kind == .local || pin.kind == .steam && pictures[pin.id] == nil {
            let image = await Task.detached(priority: .utility) { pin.picture(roots).flatMap { FilesWindow.thumbnail($0, side: 256) } }.value
            guard !Task.isCancelled else { return }
            pictures[pin.id] = image
        }
    }
}

// On a game whose external drive is not plugged in: a pin's and a tile's. What it says is in their labels.
struct DriveAwayBadge: View {
    var body: some View {
        Image(systemName: "externaldrive.badge.exclamationmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
            .padding(5).background(.yellow, in: .circle).shadow(color: .black.opacity(0.4), radius: 2, y: 1)
    }
}

// A pinned game on its way or running, over silent Steam: nothing else of MacShack is drawn, so the game gets the memory.
struct SilentSteamScreen: View {
    let title: String
    let text: String
    let playing: Bool
    let quitting: Bool
    let stuck: Bool        // Steam was asked to quit and has not
    let opening: Bool      // Steam's own screen is on its way: nothing to press
    let openNow: (() -> Void)?   // it waits for the old Steam to finish: stop waiting
    let quit: () -> Void
    let forceQuit: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            if !playing || quitting { ProgressView().tint(Color(.lightGray)) }
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(.white)
            Text(quitting ? "Quitting Steam…" : text).foregroundStyle(Color(.lightGray)).multilineTextAlignment(.center)
            if opening { if let openNow { Button("Open Steam Now", action: openNow).buttonStyle(.bordered).tint(Color(.lightGray)) } }
            else if stuck { Button("Force Quit", role: .destructive, action: forceQuit).buttonStyle(.bordered) }
            else if !quitting { Button("Quit Steam", action: quit).buttonStyle(.bordered).tint(Color(.lightGray)) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}
