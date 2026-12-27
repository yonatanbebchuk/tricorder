@preconcurrency import House
import SwiftUI

/// The sidebar as this app fills it: Home, the environments with the open one's collections under it, the received ones,
/// and at the foot the Mac the pipeline runs on.
struct AppSidebar: View {
    @Environment(Workspace.self) private var ws
    @AppStorage("tricorder.sidebar.environments") private var environmentsOpen = true
    @AppStorage("tricorder.sidebar.received") private var receivedOpen = true
    @State private var hovered: String?

    var body: some View {
        HouseSidebar(title: title, back: ws.back) {
            HouseSidebarRow(icon: "house", title: "Home", selected: ws.selection == nil, hovered: $hovered) { ws.goHome() } trailing: { hot in
                if ws.root != nil { HouseSidebarPlus(visible: hot, help: "New environment (⌘N)") { ws.requestNewEnvironment() } }
            }
            if !ws.environments.isEmpty {
                HouseSidebarHeading("Environments", open: environmentsOpen, count: ws.environments.count) { withAnimation(House.Motion.settle) { environmentsOpen.toggle() } }
                if environmentsOpen { ForEach(ws.environments) { environment($0) } }
            }
            if !ws.library.all.isEmpty {
                HouseSidebarHeading("Received", open: receivedOpen, count: ws.library.all.count) { withAnimation(House.Motion.settle) { receivedOpen.toggle() } }
                if receivedOpen {
                    ForEach(ws.library.all) { e in
                        HouseSidebarRow(icon: "tray.and.arrow.down", title: e.manifest.name, selected: ws.selection == .received(e.id), hovered: $hovered) { ws.select(.received(e.id)) } trailing: { _ in EmptyView() }
                    }
                }
            }
        } foot: {
            VStack(alignment: .leading, spacing: House.Space.xs) {
                if let trouble = ws.trouble {
                    Button { HouseSidebarState.shared.openSettings(at: SettingsMap.tools) } label: {
                        HouseLabel(text: trouble, dot: House.Tint.attention).padding(.horizontal, House.Space.sm).frame(maxWidth: .infinity, minHeight: House.Bar.control, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                HouseUserRow(name: ws.remote?.label ?? "This Mac",
                             menu: [HouseMenuItem(title: "Settings…", symbol: "gearshape", shortcut: ",") { HouseSidebarState.shared.openSettings() },
                                    HouseMenuItem(title: "Refresh", symbol: "arrow.clockwise", shortcut: "r") { Task { await ws.pull(); await ws.refresh() } }],
                             help: "Where the pipeline runs",
                             settings: { HouseSidebarState.shared.openSettings() }) {
                    HouseIcon(name: ws.remote == nil ? "desktopcomputer" : "network")
                }
            }
        }
    }

    @ViewBuilder private func environment(_ e: EnvironmentRecord) -> some View {
        let here = ws.selection?.envId == e.id
        HouseSidebarRow(icon: "viewfinder", title: e.env.name, selected: ws.selection == .environment(e.id) && ws.path.isEmpty, strong: e.isBusy, hovered: $hovered) { ws.select(.environment(e.id)) } trailing: { hot in
            if e.isBusy { ProgressView().controlSize(.mini) } else { HouseSidebarPlus(visible: hot, help: "Add a recording (⇧⌘N)") { ws.requestNewRecording(env: e.id) } }
        }
        if here {
            Group {
                collection("Recordings", "video", e.recordings.count, .recordings(e.id)) { if case .recording = $0 { true } else { false } }
                collection("Runs", "gearshape.2", e.runs.count, .runs(e.id)) { if case .run = $0 { true } else { false } }
                collection("Assets", "shippingbox", e.assets.count, .assets(e.id)) {
                    switch $0 { case .asset, .editor: true; default: false }
                }
            }
            .padding(.leading, House.Space.lg)
        }
    }

    /// The row of a collection is also the current one while one of its things is open.
    private func collection(_ title: String, _ icon: String, _ count: Int, _ s: Selection, holds: (Route) -> Bool) -> some View {
        let selected = ws.path.last.map(holds) ?? (ws.selection == s)
        return HouseSidebarRow(icon: icon, title: title, selected: selected, hovered: $hovered) { ws.select(s) } trailing: { hot in HouseSidebarCount(count, visible: hot || selected) }
    }

    private var title: String? {
        if let route = ws.path.last {
            switch route {
            case .recording(let e, let id): return ws.environment(e)?.recording(id)?.rec.name
            case .run(let e, let id): return ws.environment(e)?.run(id).map { "\($0.run.kind.label) \($0.run.id)" }
            case .asset(let e, let id), .editor(let e, let id, _): return ws.environment(e)?.asset(id)?.asset.name
            }
        }
        switch ws.selection {
        case nil: return "Home"
        case .environment(let id): return ws.environment(id)?.env.name
        case .recordings: return "Recordings"
        case .runs: return "Runs"
        case .assets: return "Assets"
        case .received(let id): return ws.library[id]?.manifest.name
        }
    }
}
