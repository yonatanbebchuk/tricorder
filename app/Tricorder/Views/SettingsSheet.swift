import AppKit
@preconcurrency import House
import SwiftUI

/// Settings on the house's frame: where the pipeline runs, the tools it needs, how the app looks.
enum SettingsMap {
    static let pipeline = "pipeline", tools = "tools", appearance = "appearance"

    @MainActor static let map = HouseSettingsMap(
        groups: [[HouseSettingsSection(pipeline, "Pipeline", icon: "gearshape.2"), HouseSettingsSection(tools, "Tools", icon: "wrench.and.screwdriver")],
                 [HouseSettingsSection(appearance, "Appearance", icon: "circle.lefthalf.filled")]],
        entries: [
            HouseSettingsEntry("where", in: pipeline, "Runs on", says: "This Mac, or another one over SSH.", words: ["compute", "remote", "ssh", "tailscale", "host"]),
            HouseSettingsEntry("folder", in: pipeline, "Project folder", says: "The tricorder checkout.", words: ["path", "root", "checkout"]),
            HouseSettingsEntry("programs", in: tools, "Programs", says: "What the pipeline calls.", words: ["colmap", "openmvs", "blender", "python", "health"]),
            HouseSettingsEntry("checkout", in: tools, "Pipeline version", says: "The checkout's revision.", words: ["update", "github", "git"]),
            HouseSettingsEntry("look", in: appearance, "Appearance", says: "Light, dark, or as the system.", words: ["theme", "dark", "light"]),
        ])
}

struct SettingsSheet: View {
    @State private var query = ""

    var body: some View {
        let state = HouseSidebarState.shared, map = SettingsMap.map
        HouseSettings(map: map, selection: Binding(get: { map.section(asked: state.settingsSection) }, set: { state.settingsSection = $0 }),
                      query: $query, done: { state.settingsOpen = false }) { section in
            switch section {
            case SettingsMap.tools: ToolsPane()
            case SettingsMap.appearance: HousePage { _ in AppearanceChoice() }
            default: PipelinePane()
            }
        }
    }
}

private struct AppearanceChoice: View {
    var body: some View {
        @Bindable var look = HouseLook.shared
        HouseAppearancePicker(selection: $look.appearance)
    }
}

/// Where the pipeline runs: this Mac's checkout, or another Mac over SSH, whose record is mirrored here.
private struct PipelinePane: View {
    @Environment(Workspace.self) private var ws

    @State private var remote = false
    @State private var host = ""
    @State private var user = NSUserName()
    @State private var path = "/Users/\(NSUserName())/Projects/tricorder"
    @State private var testing = false
    @State private var verdict = ""

    private var typed: RemoteHost { RemoteHost(host: host.trimmingCharacters(in: .whitespaces), user: user.trimmingCharacters(in: .whitespaces), path: path.trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        HousePage { _ in
            VStack(alignment: .leading, spacing: 0) {
                HouseSetting(SettingsMap.map["where"], why: "Runs start detached on the other Mac and go on while this one sleeps. The app keeps a mirror of what it shows; the videos, the dense clouds and the meshes stay there.") {
                    HouseChoice(title: remote ? "Another Mac" : "This Mac") {
                        Button("This Mac") { remote = false }
                        Button("Another Mac") { remote = true }
                    }
                }
                if remote {
                    HouseFactField(label: "Host", prompt: "macmini", text: $host)
                    HouseFactField(label: "User", text: $user)
                    HouseFactField(label: "Folder", text: $path)
                } else {
                    HouseSetting(SettingsMap.map["folder"], now: ws.remote == nil ? ws.root?.path : nil) {
                        HouseWordButton(ws.remote == nil && ws.root != nil ? "Change" : "Choose") { if let u = ProjectFolder.choose() { ws.setRoot(u) } }
                    }
                }
            }
            .padding(.horizontal, -House.Row.inset)
            if remote {
                HStack(spacing: House.Space.sm) {
                    HouseWordButton(testing ? "Trying" : "Try it") { test() }.disabled(typed.host.isEmpty || testing)
                    HouseWordButton("Use it", strong: true) { ws.setRemote(typed) }.disabled(typed.host.isEmpty || typed == ws.remote)
                    if let m = ws.remote?.mirror { HouseTextLink("Show the mirror") { ws.reveal(m) } }
                }
                if !verdict.isEmpty { HouseState(verdict.hasPrefix("Not") || verdict.contains("missing") ? .attention : .good, verdict) }
            }
        }
        .onAppear { load() }
        .onChange(of: ws.compute) { load() }
    }

    private func load() {
        if let h = ws.remote { remote = true; host = h.host; user = h.user; path = h.path } else { remote = false }
    }

    private func test() {
        testing = true
        verdict = ""
        Task { verdict = await ws.testRemote(typed); testing = false }
    }
}

private struct ToolsPane: View {
    @Environment(Workspace.self) private var ws
    @State private var updating = false
    @State private var verdict = ""

    var body: some View {
        HousePage { _ in
            if ws.root == nil {
                HouseEmpty("Tricorder does not know where its pipeline is.", action: "Choose") { HouseSidebarState.shared.settingsSection = SettingsMap.pipeline }
            } else {
                HouseState(ws.trouble == nil ? .good : .attention, ws.trouble ?? "The pipeline has all it needs.")
                HouseSection("Programs") {
                    VStack(alignment: .leading, spacing: House.Space.sm) {
                        if let h = ws.remote { line(h.label, ws.health.reachable, "does not answer. Is Tailscale on, at both ends?") }
                        line("COLMAP", ws.health.colmap, "brew install colmap")
                        line("OpenMVS", ws.health.openmvs, "./setup.sh builds it into tools/")
                        line("Blender", ws.health.blender, "expected at \(Pipeline.blender.path)")
                        line("Python", ws.health.python, "./setup.sh makes .venv")
                    }
                }
                if ws.remote != nil {
                    HouseSetting(SettingsMap.map["checkout"], now: ws.health.revision.isEmpty ? nil : ws.health.revision + (ws.remoteNeedsUpdate ? ", older than this app expects" : "")) {
                        HouseWordButton(updating ? "Updating" : "Update") {
                            updating = true
                            Task { verdict = await ws.updateRemote(); updating = false }
                        }
                        .disabled(updating || !ws.health.reachable)
                    }
                    .padding(.horizontal, -House.Row.inset)
                    if !verdict.isEmpty { Text(verdict).font(.quietLine).foregroundStyle(House.Ink.text).textSelection(.enabled) }
                }
            }
        }
        .task { await ws.checkHealth() }
    }

    private func line(_ name: String, _ ok: Bool, _ hint: String) -> some View { HouseCheckLine(ok ? .good : .bad, name, ok ? "found" : hint) }
}
