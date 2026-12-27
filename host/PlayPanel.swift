import JavaScriptCore
import SwiftUI

// A Windows game's settings in Local Games: the ones on its Properties > Compatibility page in Steam, because it is the same
// panel. steam-compat-panel.js is a function that draws with whatever pieces it is given; here they are stand-ins that write
// down what it would draw, and what Steam keeps as launch options is a line of the same KEY=VALUE tokens under the game's name.
struct PlayPanel {
    struct Choice: Decodable, Equatable { let data, label: String }
    struct Field: Decodable, Identifiable {
        let label, note, value: String   // value: the choice that is set; a switch has "1" or ""
        let isSwitch: Bool
        let choices: [Choice]
        var id: String { label }
        // The value `by` steps from the one that is set, for a controller; nil at an end.
        func stepped(_ by: Int) -> String? {
            let all = isSwitch ? ["", "1"] : choices.map(\.data), next = (all.firstIndex(of: value) ?? 0) + by
            return all.indices.contains(next) ? all[next] : nil
        }
    }
    struct Section: Decodable, Identifiable {
        let title: String
        let fields: [Field]
        var id: String { title }
    }
    private let call: JSValue, facts: String
    private static let stand = """
        (panel => (options, tool, facts, label, value) => {
          let written = options;
          globalThis.SteamClient = {Apps: {SetAppLaunchOptions: (id, text) => { written = text; }}};
          const draw = (type, props) => ({type, props}), jsx = {jsx: draw, jsxs: draw, Fragment: ""};
          const tree = panel({details: {unAppID: 1, strLaunchOptions: options, strCompatToolName: tool}}, jsx, {XY: "", Vb: "pick", y4: "switch"}, JSON.parse(facts));
          const sections = tree.props.children.map(s => ({title: s.props.label.replace("MacShack Play: ", ""), fields: s.props.children.map(f => f.props)}));
          if (label) {
            const f = sections.flatMap(s => s.fields).find(f => f.label === label);
            if (f) f.onChange(f.rgOptions ? {data: value} : value === "1");
            return written;
          }
          return JSON.stringify(sections.map(s => ({title: s.title, fields: s.fields.map(f => ({
            label: f.label, note: f.description, isSwitch: !f.rgOptions, choices: f.rgOptions || [],
            value: f.rgOptions ? f.selectedOption : f.checked ? "1" : ""}))})));
        })
        """

    /// `script`: steam-compat-panel.js; `facts`: ShackSteamWebFacts. nil: the script does not run.
    init?(script: String, facts: String) {
        guard let js = JSContext(), let make = js.evaluateScript(Self.stand), let panel = js.evaluateScript("(\(script))"),
              let call = make.call(withArguments: [panel]), call.isObject else { return nil }
        self.call = call
        self.facts = facts
    }
    // The engine by the name of its tool in Steam (ShackSteamPlay.m), which the panel looks at.
    private func run(_ options: String, _ engine: String, _ label: String = "", _ value: String = "") -> String? {
        let out = call.call(withArguments: [options, engine.isEmpty ? "macshack_proton" : "macshack_proton_\(engine)", facts, label, value])
        return out?.isString == true ? out?.toString() : nil
    }
    func sections(_ options: String, engine: String) -> [Section] {
        run(options, engine).flatMap { try? JSONDecoder().decode([Section].self, from: Data($0.utf8)) } ?? []
    }
    func changed(_ options: String, engine: String, _ field: String, to value: String) -> String {
        run(options, engine, field, value) ?? options
    }

    // This screen's; made when a panel first opens.
    @MainActor static let here: PlayPanel? = {
        guard let screen = ShackDeviceScene()?.screen, let file = Bundle.main.url(forResource: "steam-compat-panel", withExtension: "js"),
              let script = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return PlayPanel(script: script, facts: ShackSteamWebFacts(screen.bounds.size, screen.scale, screen.maximumFramesPerSecond))
    }()
}

// What is set for a game, under its name: its engine ("" or "d3dm") and its tokens.
enum WindowsSettings {
    static func engine(_ name: String) -> String { UserDefaults.standard.string(forKey: "winEngine.\(name)") ?? "" }
    static func options(_ name: String) -> String {
        let all = UserDefaults.standard
        // Until 27 December there were two settings, each with a key of its own.
        return all.string(forKey: "winOptions.\(name)") ?? [("MACSHACK_SCREEN", "winScreen"), ("MACSHACK_FPS", "winFPS")].compactMap { token, key in
            all.string(forKey: "\(key).\(name)").flatMap { $0.isEmpty ? nil : "\(token)=\($0)" }
        }.joined(separator: " ")
    }
    static func set(_ name: String, engine: String, options: String) {
        UserDefaults.standard.set(engine, forKey: "winEngine.\(name)")
        UserDefaults.standard.set(options, forKey: "winOptions.\(name)")
    }
    static func forget(_ name: String) {
        for key in ["winEngine", "winOptions", "winScreen", "winFPS"] { UserDefaults.standard.removeObject(forKey: "\(key).\(name)") }
    }
}

// Compatibility in a Windows game's menu, and Y on a controller: a pane of glass over Local Games.
struct CompatibilityPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Environment(PadNav.self) private var pad
    @Environment(\.unthemed) private var onDesktop
    let name: String
    @State private var engine = ""
    @State private var options = ""
    @State private var row = 0
    private static let engineLabel = "Engine"
    private var runs: Bool { app.playing.map(app.displayName) == name }

    // The engine is a choice of its own in Steam (the compatibility tool): the first row here.
    private var sections: [PlayPanel.Section] {
        let d3dMetal = engine == "d3dm" || WindowsSetup.group.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Windows/engine-d3dm/MadeiraEngine.dylib").path) } == true
        let engines = [PlayPanel.Choice(data: "", label: "MacShack Play")] + (d3dMetal ? [.init(data: "d3dm", label: "MacShack Play (D3DMetal)")] : [])
        let first = PlayPanel.Field(label: Self.engineLabel, note: "What draws Direct3D 11 and 12 games. D3DMetal is Apple's; some games only run on one of the two.",
                                    value: engine, isSwitch: false, choices: engines)
        return [.init(title: "engine", fields: [first])] + (PlayPanel.here?.sections(options, engine: engine) ?? [])
    }

    var body: some View {
        let sections = sections, fields = sections.flatMap(\.fields)
        ZStack {
            // Not dimmed: the cover slides up, and the edge of a dark layer would be seen coming.
            Color.clear.contentShape(.rect).ignoresSafeArea().onTapGesture { dismiss() }
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.title3.bold()).lineLimit(1)
                        Text(pad.active ? "▲ ▼ choose · ◀ ▶ change\(runs ? " · X stop" : "") · B close" : "Compatibility. Changes apply the next time it starts.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if runs { Button("Stop", systemImage: "stop.circle", role: .destructive) { ShackPlayRequestQuit() }.buttonStyle(.glass) }
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                }
                .padding(20)
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(sections) { section in
                                VStack(alignment: .leading, spacing: 6) {
                                    if section.title != "engine" { Text(section.title.capitalized).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 12) }
                                    VStack(spacing: 2) {
                                        ForEach(section.fields) { field in
                                            line(field, focused: pad.active && fields.indices.contains(row) && fields[row].id == field.id).id(field.id)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 20)
                    }
                    // Rows fade out under the title and at the bottom instead of ending at a line.
                    .mask { VStack(spacing: 0) { fade(.bottom); Color.black; fade(.top) } }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: row) { _, row in if fields.indices.contains(row) { withAnimation { scroll.scrollTo(fields[row].id, anchor: .center) } } }
                }
            }
            .frame(maxWidth: 620, maxHeight: 760)
            .clipShape(.rect(cornerRadius: 28))
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding(16)
        }
        .presentationBackground(.clear)
        // The desktop's menu bar still shows around the panel, and a full-screen cover decides for itself: no iPadOS clock over it.
        .statusBarHidden(onDesktop)
        .persistentSystemOverlays(onDesktop ? .hidden : .automatic)
        .onAppear { engine = WindowsSettings.engine(name); options = WindowsSettings.options(name) }
        .padHandler { press in   // kept as it was when the panel opened (PadNav): what is set now is read at each press
            let fields = self.sections.flatMap(\.fields)
            row = min(row, fields.count - 1)   // the other engine may have fewer
            let field = fields[row]
            switch press {
            case .up: row = max(row - 1, 0)
            case .down: row = min(row + 1, fields.count - 1)
            case .left: field.stepped(-1).map { change(field, $0) }
            case .right: field.stepped(1).map { change(field, $0) }
            case .a: if field.isSwitch { change(field, field.value.isEmpty ? "1" : "") }
            case .x: if runs { ShackPlayRequestQuit() }
            case .b: dismiss()
            default: break
            }
            return true   // modal: nothing reaches Local Games underneath
        }
    }

    private func fade(_ to: UnitPoint) -> some View {
        LinearGradient(colors: [.clear, .black], startPoint: to == .bottom ? .top : .bottom, endPoint: to).frame(height: 14)
    }

    private func line(_ field: PlayPanel.Field, focused: Bool) -> some View {
        let value = Binding { field.value } set: { change(field, $0) }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label)
                Text(field.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if field.isSwitch {
                Toggle(field.label, isOn: Binding { field.value == "1" } set: { change(field, $0 ? "1" : "") }).labelsHidden()
            } else {
                Picker(field.label, selection: value) { ForEach(field.choices, id: \.data) { Text($0.label).tag($0.data) } }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.primary.opacity(focused ? 0.18 : 0.06), in: .rect(cornerRadius: 12))
        .overlay { if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 2) } }
    }

    private func change(_ field: PlayPanel.Field, _ value: String) {
        if field.id == Self.engineLabel { engine = value }
        else if let panel = PlayPanel.here { options = panel.changed(options, engine: engine, field.label, to: value) }
        WindowsSettings.set(name, engine: engine, options: options)
    }
}
