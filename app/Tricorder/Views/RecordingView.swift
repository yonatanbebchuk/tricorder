@preconcurrency import House
import SwiftUI

struct RecordingView: View {
    let env: EnvironmentRecord
    let record: RecordingRecord

    var body: some View {
        if record.isMeasurements { MeasurementsRecordingView(env: env, record: record) }
        else if record.isMarks { MarksRecordingView(env: env, record: record) }
        else { FootageView(env: env, record: record) }
    }
}

/// What every recording's page shares: moving it to the Trash, and the runs that used it.
private struct RecordingLeaving: ViewModifier {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    @Binding var leaving: RecordingRecord?

    func body(content: Content) -> some View {
        content.trashQuestion($leaving) { $0.rec.name } says: { r in
            let deps = env.dependents(ofRecording: r.rec.id)
            return "The runs that used it stay. " + Workspace.cascadeText(recordings: deps.recordings, assets: deps.assets)
        } delete: { r in Task { await ws.deleteRecording(r) } }
    }
}

private struct UsedBy: View {
    let env: EnvironmentRecord
    let record: RecordingRecord

    var body: some View {
        let runs = env.runsUsing(recording: record.rec.id)
        if !runs.isEmpty { HouseSection("Runs on it", hanging: true) { RunRows(env: env, runs: runs.reversed()) } }
    }
}

/// Marks on a model, drawn by you or named by the pipeline: the model with them on it, then each as a row.
struct MarksRecordingView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: RecordingRecord
    @State private var leaving: RecordingRecord?
    @State private var selected: String?

    private var marks: [MarkItem] { record.rec.marks }
    private var model: AssetRecord? { record.rec.markModel.flatMap { env.asset($0) } }
    private var generated: Bool { record.isGenerated }
    private var producer: RunRecord? { record.rec.source.generatedBy.flatMap { env.run($0) } }
    private var edits: [MarkItem] { marks.filter(\.isEdit) }
    private var elements: [MarkItem] { marks.filter { !$0.isEdit } }

    /// With one chosen, that one alone.
    private var drawn: [MarkItem] { selected.flatMap { id in marks.first { $0.id == id } }.map { [$0] } ?? marks }

    var body: some View {
        HousePage { m in
            ThingHeader(name: record.rec.name)
            if let a = model, let preview = a.preview {
                EditableModelView(url: preview, overlays: Overlay.overlays(marks: drawn, levelled: a.levelled, generated: generated, prefix: "r:"), interactive: false, onPick: { _ in })
                    .frame(height: 460).framed().wide(m)
            }
            VStack(alignment: .leading, spacing: 0) {
                HouseFact("Kind", generated ? "Inventory" : "Marks")
                HouseFact("Made", Format.when(record.rec.createdAt))
                if let a = model { HouseFact("On", a.asset.name, glyph: "chevron.right") { ws.open(.asset(env.id, a.asset.id)) } }
                if let p = producer { HouseFact("By", "\(p.run.kind.label) \(p.run.id)", glyph: "chevron.right") { ws.open(.run(env.id, p.run.id)) } }
                if generated { ForEach(Array(Format.inventoryTiles(record.rec).enumerated()), id: \.offset) { _, t in HouseFact(t.1, t.0) } }
            }
            .padding(.horizontal, -House.Row.inset)
            if marks.isEmpty { HouseEmpty("No marks yet.", action: "Open the model whole") { edit() } }
            if !elements.isEmpty {
                HouseSection(generated ? "Things" : "Elements", why: generated ? "Sizes are approximate until a layout sets the scale." : nil, hanging: true) { rows(elements) }
            }
            if !edits.isEmpty { HouseSection("Edits", why: "An edit run cuts out what is marked for removal and fills the holes marked to patch.", hanging: true) { rows(edits) } }
            if generated, let img = record.mapImage {
                HouseSteps(folded: "The map") { FileImage(url: img, maxPixel: 2600).framed().onTapGesture { ws.openFile(img) } }
            }
            UsedBy(env: env, record: record)
        }
        .housePageControls {
            HouseBarButton(icon: "arrow.up.left.and.arrow.down.right", help: generated ? "Open the model whole: accept, correct or remove these" : "Open the model whole and go on marking") { edit() }.disabled(model == nil)
            HouseBarButton(icon: "map", help: "Lay out a plan with these") { ws.requestNewRun(env: env.id, kind: .layout, inputId: record.rec.id) }.disabled(elements.isEmpty)
            if !generated { HouseBarButton(icon: "scissors", help: "Edit the model by the marks") { ws.requestNewRun(env: env.id, kind: .edit, inputId: record.rec.id) }.disabled(edits.isEmpty) }
            HouseBarMenu(icon: "ellipsis", help: "More") {
                Button("Show in Finder") { ws.reveal(record.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = record }
            }
        }
        .modifier(RecordingLeaving(env: env, leaving: $leaving))
    }

    private func edit() { if let a = model { ws.open(.editor(env.id, a.asset.id, generated ? nil : record.rec.id)) } }

    private func rows(_ items: [MarkItem]) -> some View {
        HouseStack(items, first: 15) { m in
            MarkRow(mark: m, selected: m.id == selected, action: { selected = selected == m.id ? nil : m.id }) {
                if generated {
                    if let c = m.confidence { Text(String(format: "%.0f %%", c * 100)).font(.figures).foregroundStyle(House.Ink.quiet).frame(width: 40, alignment: .trailing).help("How sure the pipeline is") }
                } else {
                    RemoveButton { Task { await ws.saveMarks(record, items: marks.filter { $0.id != m.id }) } }
                }
            }
        }
    }
}

/// A small cross at a row's end.
struct RemoveButton: View {
    var help = "Remove"
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: House.Face.caption, weight: .medium)).foregroundStyle(House.Ink.quiet).frame(width: 18, height: 18).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// A measurement recording: the taped lengths, changed in place.
struct MeasurementsRecordingView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: RecordingRecord

    @State private var items: [MeasurementItem]
    @State private var north: MeasurementNorth?
    @State private var leaving: RecordingRecord?

    init(env: EnvironmentRecord, record: RecordingRecord) {
        self.env = env
        self.record = record
        _items = State(initialValue: record.rec.items)
        _north = State(initialValue: record.rec.north)
    }

    var body: some View {
        HousePage { m in
            ThingHeader(name: record.rec.name, line: "Measurements, \(Format.when(record.rec.createdAt))")
            MeasurementsEditor(env: env, items: $items, north: $north).wide(m)
            UsedBy(env: env, record: record)
        }
        .housePageControls {
            HouseBarButton(icon: "map", help: "Lay out a plan with these") { ws.requestNewRun(env: env.id, kind: .layout) }.disabled(env.models.isEmpty)
            HouseBarMenu(icon: "ellipsis", help: "More") {
                Button("Show in Finder") { ws.reveal(record.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = record }
            }
        }
        .modifier(RecordingLeaving(env: env, leaving: $leaving))
        .onChange(of: items) { _, new in if new != record.rec.items { Task { await ws.saveMeasurements(record, items: new, north: north) } } }
        .onChange(of: north) { _, new in if new != record.rec.north { Task { await ws.saveMeasurements(record, items: items, north: new) } } }
    }
}

/// A filmed walk, or a set of photos.
struct FootageView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: RecordingRecord

    @State private var showLog = false
    @State private var leaving: RecordingRecord?

    private var rec: Recording { record.rec }
    private var f: [String: JSONValue] { rec.frames.metrics }
    private var videoURL: URL {
        let p = rec.source.path
        return p.hasPrefix("/") ? URL(filePath: p) : (ws.root ?? record.dir).appending(path: p)
    }

    var body: some View {
        HousePage { m in
            ThingHeader(name: rec.name) { if rec.frames.status != .done { StatusLabel(status: rec.frames.status) } }
            if let t = record.thumbnail { FileImage(url: t, maxPixel: 1400).frame(maxWidth: .infinity, maxHeight: 340).framed() }
            if let e = rec.frames.error, rec.frames.status == .failed { HouseState(.bad, e) }
            if let sh = f.double("sharpness_median"), sh < 80 {
                Warning(text: "The frames are soft (sharpness \(Int(sh.rounded())); 150 and more is comfortable). Fewer of them will find their place.")
            }
            VStack(alignment: .leading, spacing: 0) {
                HouseFact("Kind", rec.isPhotos ? "Photos" : "Video", note: rec.isPhotos ? nil : rec.source.fileName)
                HouseFact("Added", Format.when(rec.createdAt))
                HouseFact("Footage", Format.videoLine(rec.source), note: rec.source.size.map { Format.size($0) })
                if let n = f.int("images") {
                    HouseFact("Frames", "\(n)", note: rec.isPhotos ? nil : "\(Format.number(rec.frameSettings.fps)) a second, \(rec.frameSettings.maxFrames) at most")
                }
                if let sh = f.double("sharpness_median") { HouseFact("Sharpness", "\(Int(sh.rounded()))") }
            }
            .padding(.horizontal, -House.Row.inset)
            UsedBy(env: env, record: record)
            HouseSection("Notes") { NotesField(kept: rec.notes) { t in Task { await ws.saveNotes(recording: record, t) } } }
            if showLog || record.isBusy {
                HouseSection("Log") { LogView(url: record.dir.appending(path: "logs/frames.log"), live: record.isBusy, height: 220) }
            }
        }
        .housePageControls {
            HouseBarButton(icon: "play", help: rec.isPhotos ? "Add these photos to a model" : "Scan: make a model of this") { ws.requestNewRun(env: env.id, kind: rec.isPhotos ? .extend : .scan, inputId: rec.id) }
            HouseBarMenu(icon: "ellipsis", help: "More") {
                if !rec.isPhotos { Button("Open the video") { ws.openFile(videoURL) }.disabled(!FileManager.default.fileExists(atPath: videoURL.path)) }   // it is not mirrored from another Mac
                Button("Show in Finder") { ws.reveal(record.dir) }
                Button(showLog ? "Hide the frames' log" : "Show the frames' log") { showLog.toggle() }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = record }.disabled(record.isBusy)
            }
        }
        .modifier(RecordingLeaving(env: env, leaving: $leaving))
    }
}
