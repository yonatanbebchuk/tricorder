@preconcurrency import House
import SwiftUI

/// The window: the house's sidebar and one page beside it.
struct ContentView: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        @Bindable var ws = ws
        @Bindable var frame = HouseSidebarState.shared
        Group {
            if ws.root == nil, ws.library.loaded, ws.library.all.isEmpty {
                SetupView()
            } else {
                HStack(spacing: 0) {
                    AppSidebar()
                    page.frame(maxWidth: .infinity, maxHeight: .infinity).background(House.Ink.windowGround)
                }
                .overlay(alignment: .topLeading) { HousePageBar() }
            }
        }
        .preferredColorScheme(HouseLook.shared.appearance.scheme)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .toolbar(removing: .title)
        .houseSheet(isPresented: $frame.settingsOpen, closesOnClickOutside: true) { SettingsSheet().environment(ws) }
        .sheet(isPresented: $ws.showNewEnvironment) { NewEnvironmentSheet(initialVideo: ws.pendingVideo).environment(ws) }
        .sheet(item: $ws.newRecordingFor) { ref in NewRecordingSheet(envId: ref.id, initialVideo: ws.pendingVideo, measurements: ws.newRecordingMeasurements).environment(ws) }
        .sheet(item: $ws.newRunRequest) { req in NewRunSheet(request: req).environment(ws) }
        .sheet(item: $ws.shareRequest) { req in ShareSheet(request: req).environment(ws) }
        .alert("Something went wrong", isPresented: Binding(get: { ws.lastError != nil }, set: { if !$0 { ws.lastError = nil } })) {
            Button("OK") {}
        } message: {
            Text(ws.lastError ?? "")
        }
    }

    @ViewBuilder private var page: some View {
        if let route = ws.path.last { routeView(route) } else { root }
    }

    @ViewBuilder private var root: some View {
        switch ws.selection {
        case nil:
            HomePage()
        case .environment(let id):
            if let e = ws.environment(id) { EnvironmentView(record: e).id(e.id) } else { missing }
        case .recordings(let id):
            if let e = ws.environment(id) { RecordingsView(record: e).id(e.id) } else { missing }
        case .runs(let id):
            if let e = ws.environment(id) { RunsView(record: e).id(e.id) } else { missing }
        case .assets(let id):
            if let e = ws.environment(id) { AssetsView(record: e).id(e.id) } else { missing }
        case .received(let id):
            if let e = ws.library[id] { ReceivedView(environment: e).id("\(e.id)-\(e.received)") } else { missing }
        }
    }

    @ViewBuilder private func routeView(_ route: Route) -> some View {
        switch route {
        case .recording(let e, let id):
            if let env = ws.environment(e), let r = env.recording(id) { RecordingView(env: env, record: r).id(r.id) } else { missing }
        case .run(let e, let id):
            if let env = ws.environment(e), let r = env.run(id) { RunView(env: env, record: r).id(r.id) } else { missing }
        case .asset(let e, let id):
            if let env = ws.environment(e), let a = env.asset(id) { AssetView(env: env, record: a).id(a.id) } else { missing }
        case .editor(let e, let id, let rec):
            if let env = ws.environment(e), let a = env.asset(id) { MeshEditorView(env: env, record: a, initialRecording: rec).id("editor-\(a.id)-\(rec ?? "")") } else { missing }
        }
    }

    private var missing: some View { HouseEmpty("This is no longer on disk.") }
}

/// Home: what is running, then every environment by its picture, then the ones received.
struct HomePage: View {
    @Environment(Workspace.self) private var ws

    private let columns = [GridItem(.adaptive(minimum: 190), spacing: House.Space.lg, alignment: .top)]
    private var running: [(EnvironmentRecord, RunRecord)] { ws.environments.flatMap { e in e.runs.filter(\.isRunning).map { (e, $0) } } }

    var body: some View {
        Group {
            if ws.environments.isEmpty && ws.library.all.isEmpty {
                if ws.root == nil { HouseEmpty("Tricorder does not know where its pipeline is.", action: "Settings") { HouseSidebarState.shared.openSettings() } }
                else { HouseEmpty("No environments yet. Drop a video of a place here.", action: "New environment") { ws.requestNewEnvironment() } }
            } else {
                HousePage { m in
                    if !running.isEmpty {
                        HouseSection("Running", hanging: true) {
                            ForEach(running, id: \.1.id) { e, r in
                                RecordRow(title: "\(r.run.kind.label) of \(e.env.name)", line: Self.stage(r), status: .running, trailing: Format.when(r.run.startedAt)) { ws.open(.run(e.id, r.run.id)) } lead: { EmptyView() }
                            }
                        }
                    }
                    if !ws.environments.isEmpty {
                        HouseSection("Environments") {
                            HouseTextLink("New environment", icon: "plus") { ws.requestNewEnvironment() }
                        } content: {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: House.Space.xl) {
                                ForEach(ws.environments) { e in
                                    Button { ws.select(.environment(e.id)) } label: {
                                        PictureTile(picture: e.thumbnail, title: e.env.name, line: Self.line(e), busy: e.isBusy)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !ws.library.all.isEmpty {
                        HouseSection("Received") {
                            HouseTextLink("Open a file", icon: "plus") { ws.chooseReceived() }
                        } content: {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: House.Space.xl) {
                                ForEach(ws.library.all) { e in
                                    Button { ws.select(.received(e.id)) } label: { ReceivedTile(environment: e) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in ws.dropped(urls) { ws.requestNewEnvironment(video: $0) } }
    }

    static func line(_ e: EnvironmentRecord) -> String {
        if let a = e.currentAssets.max(by: EnvironmentRecord.older) { return "\(a.asset.kind == .sitePlan ? "Site plan" : "Model"), \(Format.when(a.asset.createdAt))" }
        return e.recordings.isEmpty ? "Empty" : Format.count(e.recordings.count, "recording")
    }

    static func stage(_ r: RunRecord) -> String {
        guard let k = r.run.kind.stages.first(where: { r.run.stage($0).status == .running }) else { return "" }
        return ManifestStore.stageLabels[k] ?? k
    }
}

private struct ReceivedTile: View {
    @Environment(ReceivedLibrary.self) private var library
    let environment: ReceivedEnvironment
    @State private var cover: URL?

    var body: some View {
        PictureTile(picture: cover, title: environment.manifest.name, line: House.When.day(environment.received))
            .task(id: environment) { cover = try? await library.open("cover.jpg", of: environment) }
    }
}
