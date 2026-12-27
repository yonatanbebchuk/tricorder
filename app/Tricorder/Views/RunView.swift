@preconcurrency import House
import SwiftUI

/// One step of a run's pipeline as the page shows it: the frames stage of each footage recording first, then the
/// run's own stages. Carries where its log, preview and outputs live.
struct PipelineStep: Identifiable, Hashable {
    let key: String                 // "frames:rec1" | "sfm" | …
    let name: String                // the stage name inside its owner's manifest
    let label: String
    let blurb: String
    let stage: Stage
    let baseDir: URL                // the run dir, or the recording dir for a frames step
    let expected: Double            // seconds, for the progress bar
    var fallbackPreview: URL? = nil // a picture to show when the stage wrote none (a recording's thumbnail)
    var id: String { key }
    var logURL: URL { baseDir.appending(path: stage.log ?? "logs/\(name).log") }
    var previewURL: URL? {
        guard stage.status == .done else { return nil }
        if let p = stage.preview, let u = ManifestStore.existing(baseDir.appending(path: p)) { return u }
        return fallbackPreview.flatMap { ManifestStore.existing($0) }
    }
    /// How far along this step is, 0…1. A running step advances with the clock against its expected duration.
    func fraction(now: Date) -> Double {
        switch stage.status {
        case .done: return 1
        case .running:
            guard let a = Format.parse(stage.startedAt) else { return 0.05 }
            return min(0.96, max(0.04, now.timeIntervalSince(a) / max(expected, 1)))
        case .failed, .cancelled, .interrupted:
            guard let d = stage.duration else { return 0.3 }
            return min(0.9, max(0.1, d / max(expected, 1)))
        default: return 0
        }
    }
}

/// A run: what went in, what comes out, and its steps, each opening to its picture, its files and its log.
struct RunView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: RunRecord

    @State private var selected = ""
    @State private var showLog = false
    @State private var cancelling = false
    @State private var leaving: RunRecord?

    private var run: Run { record.run }
    private var running: Bool { record.isRunning }
    private var inputAsset: AssetRecord? { run.inputAssetId.flatMap { env.asset($0) } }
    private var inputRecordings: [RecordingRecord] { run.inputRecordingIds.compactMap { env.recording($0) } }
    private var outputAsset: AssetRecord? { run.outputAsset.flatMap { env.asset($0) } }
    private var outputRecording: RecordingRecord? { run.outputAsset.flatMap { env.recording($0) } }
    private var parentRun: RunRecord? { run.waitsFor.flatMap { env.run($0) } }
    private var dependants: [RunRecord] { env.runsWaiting(on: run.id) }

    private var steps: [PipelineStep] {
        var s: [PipelineStep] = []
        for r in inputRecordings where r.rec.isFootage {
            s.append(PipelineStep(key: "frames:\(r.rec.id)", name: "frames", label: inputRecordings.filter(\.rec.isFootage).count > 1 ? "Frames · \(r.rec.name)" : "Frames",
                                  blurb: ManifestStore.stageBlurbs["frames"] ?? "", stage: r.rec.frames, baseDir: r.dir, expected: expected("frames"),
                                  fallbackPreview: r.thumbnail))
        }
        for k in run.kind.stages {
            s.append(PipelineStep(key: k, name: k, label: ManifestStore.stageLabels[k] ?? k, blurb: ManifestStore.stageBlurbs[k] ?? "",
                                  stage: run.stage(k), baseDir: record.dir, expected: expected(k),
                                  fallbackPreview: k == "preview" ? record.dir.appending(path: "thumb.jpg") : nil))
        }
        return s
    }
    private func expected(_ stage: String) -> Double {
        env.typicalDuration(of: stage, kind: run.kind) ?? RunKind.typicalSeconds[stage] ?? 60
    }

    var body: some View {
        HousePage { m in
            ThingHeader(name: "\(run.kind.label) \(run.id)", line: run.label) { StatusLabel(status: run.status) }
            ForEach(Format.warnings(recording: inputRecordings.first?.rec, run: run), id: \.self) { Warning(text: $0) }
            facts
            HouseSection("Steps", hanging: true) {
                TimelineView(.periodic(from: .now, by: running ? 1 : 3600)) { ctx in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(steps) { step in
                            StepRow(step: step, now: ctx.date, selected: step.key == selected) { selected = selected == step.key ? "" : step.key }
                            if step.key == selected { StepDetail(record: record, step: step, showLog: $showLog).padding(.horizontal, House.Row.inset).padding(.bottom, House.Space.md) }
                        }
                    }
                }
            }
        }
        .housePageControls {
            if running {
                HouseBarButton(icon: "stop", help: "Stop the run") { cancelling = true }
            } else if run.isQueued && parentRun != nil {
                HouseBarButton(icon: "play", help: "Start now, if what it waits for is there") { Task { await ws.startRun(record) } }
            } else {
                HouseBarButton(icon: "play", help: "Run again. Finished steps are kept.") { Task { await ws.startRun(record) } }
            }
            HouseBarButton(icon: "text.alignleft", help: "The step's log (⌘L)", active: showLog, shortcut: KeyboardShortcut("l", modifiers: .command)) {
                if selected.isEmpty { selected = defaultSelection; showLog = true } else { showLog.toggle() }
            }
            HouseBarMenu(icon: "ellipsis", help: "More") {
                Button("Show in Finder") { ws.reveal(record.dir) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = record }.disabled(running)
            }
        }
        .confirmationDialog("Stop this run?", isPresented: $cancelling) {
            Button("Stop", role: .destructive) { Task { await ws.cancelRun(record) } }
        } message: { Text("The step in progress stops; finished steps are kept.") }
        .trashQuestion($leaving) { "run \($0.run.id)" } says: { $0.run.outputAsset != nil ? "What it made stays." : "Its working files go with it." } delete: { r in Task { await ws.deleteRun(r) } }
        .onAppear { if selected.isEmpty { selected = defaultSelection } }
        .onChange(of: run.status) { _, _ in if !running { selected = defaultSelection } }
    }

    /// The step that is running, else the last one that did anything, else the first.
    private var defaultSelection: String {
        steps.first { $0.stage.status == .running }?.key ?? steps.last { $0.stage.status != .pending }?.key ?? steps.first?.key ?? ""
    }

    private var totalDuration: Double? {
        guard let a = Format.parse(run.startedAt) else { return nil }
        let b = Format.parse(run.finishedAt) ?? (running ? Date() : nil)
        return b.map { $0.timeIntervalSince(a) }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let a = inputAsset { HouseFact("From", a.asset.name, glyph: "chevron.right") { ws.open(.asset(env.id, a.asset.id)) } }
            else if let p = parentRun { HouseFact("From", "What run \(p.run.id) makes", note: p.run.kind.label, glyph: "chevron.right") { ws.open(.run(env.id, p.run.id)) } }
            ForEach(inputRecordings) { r in HouseFact(r.id == inputRecordings.first?.id ? (inputAsset == nil && parentRun == nil ? "From" : "With") : "", r.rec.name, note: r.rec.inputKind.label.lowercased(), glyph: "chevron.right") { ws.open(.recording(env.id, r.rec.id)) } }
            if let a = outputAsset { HouseFact("Made", a.asset.name, glyph: "chevron.right") { ws.open(.asset(env.id, a.asset.id)) } }
            else if let r = outputRecording { HouseFact("Made", r.rec.name, glyph: "chevron.right") { ws.open(.recording(env.id, r.rec.id)) } }
            else { HouseFact("Makes", run.kind.outputLabel) }
            HouseFact("Settings", Format.settingsLine(run))
            if run.startedAt != nil { HouseFact("Started", Format.when(run.startedAt), note: Format.duration(totalDuration)) }
            if run.isQueued, let p = parentRun { HouseFact("Waits for", "\(p.run.kind.label) \(p.run.id)", note: p.run.status.rawValue) }
            ForEach(dependants) { d in HouseFact("Then", "\(d.run.kind.label) \(d.run.id)", note: d.run.status.rawValue, glyph: "chevron.right") { ws.open(.run(env.id, d.run.id)) } }
        }
        .padding(.horizontal, -House.Row.inset)
    }
}

/// One step: a dot for where it stands, its name, what it reported, how long it took or has left; while it runs, a line
/// that fills with the clock against how long it usually takes.
private struct StepRow: View {
    let step: PipelineStep
    let now: Date
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: House.Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: House.Space.sm + 2) {
                    Circle().fill(step.stage.status.color).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                    Text(step.label).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(step.stage.status == .pending ? House.Ink.quiet : House.Ink.selected).lineLimit(1)
                    Text(Format.stageMetrics(step.name, step.stage.metrics)).font(.quietLine).foregroundStyle(House.Ink.quiet).lineLimit(1)
                    Spacer(minLength: House.Space.sm)
                    Text(timing).font(.figures).foregroundStyle(House.Ink.quiet).lineLimit(1).fixedSize()
                }
                if step.stage.status == .running {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(House.Ink.tagFill)
                            Capsule().fill(House.Ink.selected).frame(width: geo.size.width * step.fraction(now: now)).animation(.linear(duration: 1), value: now)
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, House.Row.inset).padding(.vertical, House.Space.xs + 2)
            .frame(minHeight: House.Row.height - 4)
            .background(HousePill(hot: hovered, selected: selected))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private var timing: String {
        switch step.stage.status {
        case .done: return Format.duration(step.stage.duration)
        case .running:
            let left = max(0, step.expected - (Format.parse(step.stage.startedAt).map { now.timeIntervalSince($0) } ?? 0))
            return left < 5 ? "any moment now" : "about \(Format.duration(left)) left"
        case .pending: return "about \(Format.duration(step.expected))"
        default: return step.stage.status.rawValue
        }
    }
}

/// A step opened: what it made to look at, what went wrong, its files, and its log when asked.
private struct StepDetail: View {
    @Environment(Workspace.self) private var ws
    let record: RunRecord
    let step: PipelineStep
    @Binding var showLog: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: House.Space.sm) {
            HStack(spacing: 0) {
                Text(step.stage.startedAt == nil ? "Not started" : "Started \(Format.when(step.stage.startedAt))").font(.quietLine).foregroundStyle(House.Ink.quiet)
                if !step.blurb.isEmpty { HouseWhy(text: step.blurb) }
                Spacer()
                HouseTextLink(showLog ? "Hide the log" : "Log") { showLog.toggle() }
            }
            if let e = step.stage.error, step.stage.status != .done { HouseState(step.stage.status == .failed ? .bad : .attention, e) }
            if step.name == "preview", step.stage.status == .done, let u = ManifestStore.existing(record.dir.appending(path: "preview.usdz")) {
                ModelViewer(url: u).frame(height: 360).framed()
            } else if let p = step.previewURL {
                FileImage(url: p, maxPixel: 1400).frame(maxWidth: .infinity, maxHeight: 360).framed()
            }
            if showLog { LogView(url: step.logURL, live: step.stage.status == .running) }
            if !step.stage.outputs.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HouseStack(step.stage.outputs, first: 4) { f in
                        let url = step.baseDir.appending(path: f.path)
                        RecordRow(title: f.label.isEmpty ? f.path : f.label, line: f.label.isEmpty ? "" : f.path, trailing: Format.size(f.size)) { ws.openFile(url) } lead: { EmptyView() }
                            .contextMenu { Button("Show in Finder") { ws.reveal(url) } }
                    }
                }
                .padding(.horizontal, -House.Row.inset)
            }
        }
    }
}
