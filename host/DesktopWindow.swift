import SwiftUI
import UIKit

// One desktop window: the same rounded corners everywhere, one gray from top to bottom (light gray in light mode, as
// the system is set), and a title bar with no bar of
// its own: close, minimize and zoom on the left, the title in the middle. underBar: the content runs to the window's
// top and the title bar floats over it with no title (Settings, whose sidebar reaches the top and names its own pane).
// On iPad it drags by the title bar and resizes from the bottom-right corner; on iPhone (compact) it fills the work area.
// The green button gives it the whole screen, its content clear of the island and the corners (fullInsets). Only the front window's .padHandlers listen (padActive).
struct WindowChrome<Content: View>: View {
    let window: DeskWindow
    let state: DesktopState
    let title: String
    let underBar: Bool
    let fullInsets: EdgeInsets
    let content: Content
    @State private var dragStart: CGRect?
    @State private var resizeStart: CGRect?
    @GestureState private var touching = false   // off when a drag ends, also one the system cut short
    @Environment(\.padActive) private var deskListens   // false under the Steam setup cover

    static var barHeight: CGFloat { 38 }
    static var gray: Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0x2b / 255, green: 0x2c / 255, blue: 0x31 / 255, alpha: 1)
                                                         : UIColor(red: 0xec / 255, green: 0xec / 255, blue: 0xee / 255, alpha: 1) })
    }

    init(window: DeskWindow, state: DesktopState, title: String, underBar: Bool = false, fullInsets: EdgeInsets = EdgeInsets(),
         @ViewBuilder content: () -> Content) {
        self.window = window
        self.state = state
        self.title = title
        self.underBar = underBar
        self.fullInsets = fullInsets
        self.content = content()
    }

    private var active: Bool { state.stack.frontWindow?.id == window.id }
    private var fixed: Bool { state.stack.compact || window.zoomed }   // no drag, no resize
    private var full: Bool { window.zoomed && active }

    var body: some View {
        let f = state.stack.frame(of: window)
        let shape = RoundedRectangle(cornerRadius: full ? 0 : state.stack.compact ? 14 : 18, style: .continuous)
        ZStack(alignment: .top) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, underBar ? 0 : Self.barHeight)
                .environment(\.padActive, active && deskListens && state.moving == nil)   // hidden while a pin moves
            titleBar
        }
        .padding(full ? fullInsets : EdgeInsets())
        .frame(width: f.width, height: f.height)
        .background(Self.gray)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(full ? 0 : active ? 0.14 : 0.07), lineWidth: 1) }
        .shadow(color: .black.opacity(active ? 0.5 : 0.3), radius: active ? 28 : 14, y: active ? 14 : 6)
        .overlay(alignment: .bottomTrailing) { if !fixed { resizeHandle } }
        .position(x: f.midX, y: f.midY)
        // A tap brings a window behind to the front. Only then: listening on the front window too kept its menus
        // (Settings' pickers) from opening.
        .simultaneousGesture(TapGesture().onEnded { state.stack.raise(id: window.id) }, including: active ? .subviews : .all)
        .onChange(of: touching) { _, on in
            guard !on, dragStart != nil || resizeStart != nil else { return }
            state.stack.remember(id: window.id)
            (dragStart, resizeStart) = (nil, nil)
        }
        .transition(.scale(scale: 0.92).combined(with: .opacity))
    }

    private var titleBar: some View {
        ZStack {
            if !underBar {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary.opacity(active ? 0.9 : 0.5)).lineLimit(1)
            }
            HStack(spacing: 0) {
                light(Color(rgb: 0xff5f57), "xmark", "Close") { state.stack.close(id: window.id) }
                light(Color(rgb: 0xfebc2e), "minus", "Minimize") { state.stack.minimize(id: window.id) }
                light(Color(rgb: 0x28c840), full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      full ? "Exit Full Screen" : "Full Screen") { state.stack.toggleZoom(id: window.id) }
                Spacer()
            }
            .padding(.leading, 13)
        }
        .frame(height: Self.barHeight)
        .frame(maxWidth: .infinity)   // under the bar, the content keeps its top 38 pt free of controls
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("desk"))
            .onChanged { v in
                guard !fixed else { return }
                if dragStart == nil { dragStart = window.frame; state.stack.raise(id: window.id) }
                if let s = dragStart { state.stack.move(id: window.id, to: s.offsetBy(dx: v.translation.width, dy: v.translation.height)) }
            }
            .updating($touching) { _, on, _ in on = true })
    }

    // Close, minimize, zoom: colored on the front window, gray behind it.
    private func light(_ color: Color, _ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.22)) { action() } } label: {
            Circle().fill(active ? color : Color.primary.opacity(0.2)).frame(width: 13, height: 13)
                .overlay {
                    Image(systemName: symbol).font(.system(size: 7.5, weight: .black)).foregroundStyle(.black.opacity(active ? 0.45 : 0))
                }
                .frame(width: 23, height: Self.barHeight)   // the whole height of the bar, side by side: easy to hit
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // The bottom-right corner: drag to resize (Window > Bigger and Smaller in the menu bar step it too).
    private var resizeHandle: some View {
        Canvas { ctx, s in
            for k in 0..<2 {
                let o = CGFloat(k) * 5 + 4
                var line = Path()
                line.move(to: CGPoint(x: s.width - o - 7, y: s.height - o))
                line.addLine(to: CGPoint(x: s.width - o, y: s.height - o - 7))
                ctx.stroke(line, with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        .frame(width: 30, height: 30).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("desk"))
                .onChanged { v in
                    if resizeStart == nil { resizeStart = window.frame; state.stack.raise(id: window.id) }
                    if let s = resizeStart {
                        state.stack.move(id: window.id, to: CGRect(origin: s.origin, size: CGSize(width: s.width + v.translation.width,
                                                                                                height: s.height + v.translation.height)))
                    }
                }
                .updating($touching) { _, on, _ in on = true })
            .accessibilityHidden(true)
    }
}
