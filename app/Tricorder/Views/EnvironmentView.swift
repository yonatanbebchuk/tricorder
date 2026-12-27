@preconcurrency import House
import SwiftUI

/// The environment page: what it currently is (assets), how it got there (runs), and what was sensed (recordings).
struct EnvironmentView: View {
    @Environment(Workspace.self) private var ws
    let record: EnvironmentRecord

    @State private var name: String
    @FocusState private var nameFocused: Bool
    @State private var leaving: EnvironmentRecord?

    init(record: EnvironmentRecord) {
        self.record = record
        _name = State(initialValue: record.env.name)
    }

    private var canRun: Bool { !record.recordings.isEmpty || !record.assets.isEmpty }

    var body: some View {
        HousePage { m in
            header
            if record.assets.isEmpty && record.recordings.isEmpty {
                HouseEmpty("Nothing here yet. Drop a video of the place.", action: "Add a recording") { ws.requestNewRecording(env: record.id) }
            }
            if !record.currentAssets.isEmpty {
                HouseSection("Now") {
                    if record.assets.count > record.currentAssets.count { HouseTextLink("All \(record.assets.count)") { ws.select(.assets(record.id)) } }
                } content: {
                    CurrentAssets(env: record).wide(m, 960)
                }
            }
            if !record.runs.isEmpty {
                HouseSection("Runs", why: "Every processing job, newest first. Each publishes one asset, and earlier ones are kept.", hanging: true) {
                    HouseTextLink("New run", icon: "plus") { ws.requestNewRun(env: record.id) }
                } content: { RunRows(env: record, runs: record.runs.reversed()) }
            }
            if !record.recordings.isEmpty {
                HouseSection("Recordings", why: "What was sensed: filmed walks, photos, tape measurements and marks.", hanging: true) {
                    HouseTextLink("Add", icon: "plus") { ws.requestNewRecording(env: record.id) }
                } content: { RecordingRows(env: record, recordings: record.recordings.reversed()) }
            }
            HouseSection("Notes") { NotesField(kept: record.env.notes) { t in Task { await ws.saveNotes(environment: record, t) } } }
        }
        .housePageControls {
            HouseBarButton(icon: "video.badge.plus", help: "Add a recording (⇧⌘N)") { ws.requestNewRecording(env: record.id) }
            HouseBarButton(icon: "play", help: "New run (⇧⌘R)") { ws.requestNewRun(env: record.id) }.disabled(!canRun)
            HouseBarButton(icon: "square.and.arrow.up", help: "Share the environment (⇧⌘S)") { ws.requestShare(env: record.id) }.disabled(record.assets.isEmpty)
            HouseBarMenu(icon: "ellipsis", help: "More") {
                Button("Rename") { nameFocused = true }
                Button("Show in Finder") { ws.reveal(record.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = record }.disabled(record.isBusy)
            }
        }
        .trashQuestion($leaving) { $0.env.name } says: { _ in "All its recordings, runs and assets go with it." } delete: { e in Task { await ws.deleteEnvironment(e) } }
        .onChange(of: record.env.name) { _, new in if !nameFocused { name = new } }
        .onChange(of: nameFocused) { _, f in if !f { commitName() } }
        .dropDestination(for: URL.self) { urls, _ in ws.dropped(urls) { ws.requestNewRecording(env: record.id, video: $0) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: House.Space.xs) {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(House.Face.display(House.Face.name)).foregroundStyle(House.Ink.selected)
                .focused($nameFocused)
                .onSubmit { nameFocused = false }
            HStack(spacing: House.Space.sm) {
                Text("Since \(Format.when(record.env.createdAt))").font(.line).foregroundStyle(House.Ink.quiet)
                if record.isBusy { StatusLabel(status: .running) }
            }
        }
    }

    private func commitName() {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = record.env.name }
        Task { await ws.rename(record, to: name) }
    }
}

/// The newest asset of each kind, side by side: a model to turn about, a plan as its drawing.
struct CurrentAssets: View {
    let env: EnvironmentRecord
    var body: some View {
        HStack(alignment: .top, spacing: House.Space.lg) { ForEach(env.currentAssets) { AssetShowcase(env: env, record: $0) } }
    }
}

struct AssetShowcase: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: AssetRecord

    var body: some View {
        VStack(alignment: .leading, spacing: House.Space.sm) {
            Group {
                if record.isModel, let preview = record.preview {
                    ModelViewer(url: preview)
                } else if let o = record.overlay {
                    PlanDrawing(overlay: o, picture: record.planImage, layers: [.boundary, .dimensions, .openings], rotation: o.longestSideAngle(nil))
                        .contentShape(Rectangle()).onTapGesture { ws.open(.asset(env.id, record.asset.id)) }
                } else if let img = record.planImage {
                    FileImage(url: img, maxPixel: 1600).onTapGesture { ws.open(.asset(env.id, record.asset.id)) }
                } else {
                    HouseEmpty("No picture yet")
                }
            }
            .frame(height: 320).frame(maxWidth: .infinity).framed()
            RecordRow(title: record.asset.name, line: record.asset.kind.label, trailing: Format.when(record.asset.createdAt)) { ws.open(.asset(env.id, record.asset.id)) } lead: { EmptyView() }
                .padding(.horizontal, -House.Row.inset)
        }
    }
}

/// Runs as rows: what kind, on what, where it stands.
struct RunRows: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let runs: [RunRecord]
    @State private var leaving: RunRecord?

    var body: some View {
        HouseStack(runs) { r in
            RecordRow(title: r.run.label.isEmpty ? "\(r.run.kind.label) \(r.run.id)" : "\(r.run.kind.label) \(r.run.id), \(r.run.label)",
                      line: env.inputName(of: r.run), status: r.run.status, trailing: Format.when(r.run.createdAt)) { ws.open(.run(env.id, r.run.id)) } lead: { HouseIcon(name: r.run.kind.symbol) }
                .contextMenu {
                    if let a = r.run.outputAsset, env.asset(a) != nil { Button("Open what it made") { ws.open(.asset(env.id, a)) } }
                    if let a = r.run.outputAsset, env.recording(a) != nil { Button("Open what it made") { ws.open(.recording(env.id, a)) } }
                    Button("Show in Finder") { ws.reveal(r.dir) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { leaving = r }.disabled(r.isRunning)
                }
        }
        .trashQuestion($leaving) { "run \($0.run.id)" } says: { $0.run.outputAsset != nil ? "What it made stays." : "Its working files go with it." } delete: { r in Task { await ws.deleteRun(r) } }
    }
}

/// Recordings as rows with a picture.
struct RecordingRows: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let recordings: [RecordingRecord]
    @State private var leaving: RecordingRecord?

    var body: some View {
        HouseStack(recordings) { r in
            RecordRow(title: r.rec.name, line: Self.line(r, env), status: r.rec.isFootage ? r.rec.frames.status : nil, trailing: Format.when(r.rec.createdAt)) { ws.open(.recording(env.id, r.rec.id)) } lead: {
                RowPicture(url: r.thumbnail, symbol: r.isGenerated ? "tag" : r.rec.inputKind.symbol)
            }
            .contextMenu {
                Button("Show in Finder") { ws.reveal(r.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = r }.disabled(r.isBusy)
            }
        }
        .trashQuestion($leaving) { $0.rec.name } says: { r in
            let deps = env.dependents(ofRecording: r.rec.id)
            return "The runs that used it stay. " + Workspace.cascadeText(recordings: deps.recordings, assets: deps.assets)
        } delete: { r in Task { await ws.deleteRecording(r) } }
    }

    static func line(_ r: RecordingRecord, _ env: EnvironmentRecord) -> String {
        if r.isMeasurements { return Format.count(r.rec.items.count, "tape measurement") + (r.rec.north != nil ? ", north" : "") }
        if r.isMarks {
            let on = env.asset(r.rec.markModel ?? "")?.asset.name ?? r.rec.markModel ?? "a model"
            return (r.isGenerated ? Format.count(r.rec.marks.count, "thing") : Format.count(r.rec.marks.count, "mark")) + " on " + on
        }
        return Format.videoLine(r.rec.source)
    }
}

/// Assets as rows with a picture.
struct AssetRows: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let assets: [AssetRecord]
    @State private var leaving: AssetRecord?

    var body: some View {
        HouseStack(assets) { a in
            RecordRow(title: a.asset.name, line: "\(a.asset.kind.label) from run \(a.asset.runId)", trailing: Format.when(a.asset.createdAt)) { ws.open(.asset(env.id, a.asset.id)) } lead: {
                RowPicture(url: a.thumbnail, symbol: a.asset.kind.symbol)
            }
            .contextMenu {
                Button("Share…") { ws.requestShare(env: env.id, asset: a.asset.id) }
                Button("Show in Finder") { ws.reveal(a.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = a }
            }
        }
        .trashQuestion($leaving) { $0.asset.name } says: { a in
            let deps = env.dependents(ofAsset: a.asset.id)
            return "The runs that made or used it stay. " + Workspace.cascadeText(recordings: deps.recordings, assets: deps.assets)
        } delete: { a in Task { await ws.deleteAsset(a) } }
    }
}
