@preconcurrency import House
import SwiftUI

/// The page of a 3D model or a site plan: the thing itself first, its numbers, then what was made of it.
struct AssetView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: AssetRecord

    @State private var leaving: AssetRecord?
    @State private var showInventory = true
    @State private var showMarks = true

    private var asset: Asset { record.asset }
    private var producer: RunRecord? { env.run(asset.runId) }
    private var supersededBy: AssetRecord? { env.currentAssets.contains { $0.id == record.id } ? nil : env.currentAssets.first { $0.asset.kind == asset.kind } }
    private var derivedPlans: [AssetRecord] {
        env.runsUsing(asset: asset.id).compactMap { $0.run.outputAsset }.compactMap { env.asset($0) }.sorted { $0.asset.createdAt > $1.asset.createdAt }
    }
    private func working(_ kind: RunKind) -> Bool { env.runsUsing(asset: asset.id).contains { $0.isRunning && $0.run.kind == kind } }
    private var inventory: RecordingRecord? { record.isModel ? env.inventory(for: record) : nil }
    private var marksHere: [RecordingRecord] { record.isModel ? env.humanMarks(for: record) : [] }
    private var hasEdits: Bool { marksHere.contains { $0.rec.marks.contains(where: \.isEdit) } }

    /// The inventory's things and your marks drawn over the model; what you rejected or marked for removal is left out.
    private var overlays: [Overlay] {
        var out: [Overlay] = []
        let rejected = Set(marksHere.flatMap { $0.rec.marks }.filter { $0.reject == true || ($0.isEdit && $0.cls == "remove") }.compactMap(\.entity))
        if showInventory, let inv = inventory {
            out += Overlay.overlays(marks: inv.rec.marks.filter { !rejected.contains($0.entity ?? $0.id) }, levelled: record.levelled, generated: true, prefix: "e:")
        }
        if showMarks {
            for r in marksHere {
                out += Overlay.overlays(marks: r.rec.marks.filter { $0.entity == nil || $0.isEdit }, levelled: record.levelled, generated: false, prefix: "m:\(r.rec.id)/")
            }
        }
        return out
    }

    var body: some View {
        HousePage { m in
            ThingHeader(name: asset.name) { if supersededBy != nil { HouseLabel(text: "earlier", dot: House.Ink.quiet) } }
            if asset.kind == .sitePlan, let o = record.overlay { SitePlanView(record: record, overlay: o).wide(m) } else { viewer.wide(m) }
            facts
            if asset.kind == .sitePlan, let o = record.overlay { PlanQuantities(overlay: o) }
            if let t = record.transform { ScaleSection(transform: t) }
            if record.isModel {
                things
                plans
            }
            if asset.kind == .sitePlan, let preview = record.preview {
                HouseSteps(folded: "The model at true scale") { ModelViewer(url: preview).frame(height: 460).framed() }
            }
            FilesSection(record: record)
        }
        .housePageControls { controls }
        .trashQuestion($leaving) { $0.asset.name } says: { a in
            let deps = env.dependents(ofAsset: a.asset.id)
            return "The runs that made or used it stay. " + Workspace.cascadeText(recordings: deps.recordings, assets: deps.assets)
        } delete: { a in Task { await ws.deleteAsset(a) } }
    }

    @ViewBuilder private var controls: some View {
        if record.isModel {
            HouseBarButton(icon: "arrow.up.left.and.arrow.down.right", help: "Open the model whole: mark, measure and correct it") { ws.open(.editor(env.id, asset.id, nil)) }.disabled(record.preview == nil)
            HouseBarButton(icon: "pencil.and.outline", help: "New marks on this model") { newMarks() }.disabled(record.preview == nil)
        }
        HouseBarButton(icon: "square.and.arrow.up", help: "Share the environment, made from this") { ws.requestShare(env: env.id, asset: asset.id) }.disabled(record.preview == nil)
        HouseBarMenu(icon: "ellipsis", help: "More") {
            if record.isModel {
                Button("Identify what is there…") { ws.requestNewRun(env: env.id, kind: .identify, inputId: asset.id) }.disabled(working(.identify))
                Button("Lay out a site plan…") { ws.requestNewRun(env: env.id, kind: .layout, inputId: asset.id) }.disabled(working(.layout) || !record.hasTexturedMesh)
                Button("Edit by the marks…") { ws.requestNewRun(env: env.id, kind: .edit, inputId: asset.id) }.disabled(!hasEdits)
                Divider()
            }
            if record.has("site_plan.dxf") { Button("Open the DXF") { ws.openFile(record.url("site_plan.dxf")) } }
            if record.has("site_plan.pdf") { Button("Open the PDF") { ws.openFile(record.url("site_plan.pdf")) } }
            Button("Show in Finder") { ws.reveal(record.dir) }
            Divider()
            Button("Move to Trash…", role: .destructive) { leaving = record }
        }
    }

    @ViewBuilder private var viewer: some View {
        if let preview = record.preview {
            VStack(alignment: .leading, spacing: House.Space.sm) {
                EditableModelView(url: preview, overlays: overlays, interactive: false, onPick: { _ in }).frame(height: 520).framed()
                if inventory != nil || !marksHere.isEmpty {
                    ShownMenu(options: (inventory != nil ? [("Inventory", $showInventory)] : []) + (marksHere.isEmpty ? [] : [("Your marks", $showMarks)]))
                }
            }
        } else if let img = record.planImage {
            FileImage(url: img, maxPixel: 2600).frame(maxHeight: 640).framed().onTapGesture { ws.openFile(img) }
        } else {
            HouseEmpty("No model to show yet.\(record.hasTexturedMesh ? " Run \(asset.runId) again to export one." : "")")
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            HouseFact("Kind", asset.kind.label)
            HouseFact("Made", Format.when(asset.createdAt))
            if let p = producer {
                HouseFact("By", "\(p.run.kind.label) \(p.run.id)", note: env.inputName(of: p.run), glyph: "chevron.right") { ws.open(.run(env.id, p.run.id)) }
            } else { HouseFact("By", "Run \(asset.runId)", note: "deleted") }
            if let s = producer?.run.inputAssetId.flatMap({ env.asset($0) }) { HouseFact("From", s.asset.name, glyph: "chevron.right") { ws.open(.asset(env.id, s.asset.id)) } }
            if let s = supersededBy { HouseFact("Newer", s.asset.name, glyph: "chevron.right") { ws.open(.asset(env.id, s.asset.id)) } }
            ForEach(Array(Format.assetTiles(asset).enumerated()), id: \.offset) { _, t in HouseFact(t.1, t.0) }
        }
        .padding(.horizontal, -House.Row.inset)
    }

    private func newMarks() {
        Task {
            if let id = await ws.createMarksRecording(env: env.id, name: "Marks on \(asset.name)", model: asset.id, items: [], open: false) { ws.open(.editor(env.id, asset.id, id)) }
        }
    }

    private var things: some View {
        HouseSection("What is there", why: "Identify parts the frames into regions, has a vision-language model name each, and lifts the names onto the model. You accept, correct or remove them with the model open whole.", hanging: true) {
            HouseTextLink(working(.identify) ? "Identifying" : inventory == nil ? "Identify" : "Identify again") { ws.requestNewRun(env: env.id, kind: .identify, inputId: asset.id) }.disabled(working(.identify))
        } content: {
            if let inv = inventory {
                HouseStack(inv.rec.marks, first: 6) { MarkRow(mark: $0) }
                RecordRow(title: inv.rec.name, line: "The whole inventory, \(Format.count(inv.rec.marks.count, "thing"))") { ws.open(.recording(env.id, inv.rec.id)) } lead: { HouseIcon(name: "tag") }
            }
            ForEach(marksHere) { r in RecordRow(title: r.rec.name, line: Format.count(r.rec.marks.count, "mark"), trailing: Format.when(r.rec.createdAt)) { ws.open(.recording(env.id, r.rec.id)) } lead: { HouseIcon(name: "pencil.and.outline") } }
        }
    }

    private var plans: some View {
        let measured = env.measurementRecordings.reduce(0) { $0 + $1.rec.items.count }
        return HouseSection("Site plans", why: "A layout turns this model into a plan. With tape measurements it is at true scale; without, the scale is estimated from the camera's height, about ±10 %.", hanging: true) {
            HStack(spacing: 0) {
                if measured == 0 { HouseTextLink("Add measurements") { ws.requestNewRecording(env: env.id, measurements: true) } }
                HouseTextLink(working(.layout) ? "Laying out" : derivedPlans.isEmpty ? "Lay out" : "Lay out again") { ws.requestNewRun(env: env.id, kind: .layout, inputId: asset.id) }
                    .disabled(working(.layout) || !record.hasTexturedMesh)
            }
        } content: {
            AssetRows(env: env, assets: derivedPlans)
            if measured > 0 { HouseFact("Taped", Format.count(measured, "length")) }
        }
    }
}

/// A mark or a named thing on a line: a dot in its colour, its name, what it is and how big.
struct MarkRow<Trailing: View>: View {
    let mark: MarkItem
    var selected = false
    var action: (() -> Void)? = nil
    @ViewBuilder var trailing: () -> Trailing
    @State private var hovered = false

    static func line(_ m: MarkItem) -> String {
        [m.cls + (m.material.map { ", \($0)" } ?? ""), m.areaM2.map { String(format: "%.1f m²", $0) }, m.heightM.map { String(format: "%.1f m tall", $0) },
         m.reject == true ? "rejected" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: House.Space.sm + 2) {
            Circle().fill(Overlay.swiftColor(mark)).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            Text(mark.displayName).font(.line).foregroundStyle(House.Ink.selected).lineLimit(1)
            Spacer(minLength: House.Space.sm)
            Text(Self.line(mark)).font(.quietLine).foregroundStyle(House.Ink.quiet).lineLimit(1)
            trailing()
        }
        .padding(.horizontal, House.Row.inset)
        .frame(minHeight: House.Page.fact)
        .background(HousePill(hot: hovered && action != nil, selected: selected))
        .contentShape(Rectangle())
        .houseTap(action)
        .onHover { hovered = $0 }
        .help(mark.note ?? "")
    }
}
extension MarkRow where Trailing == EmptyView {
    init(mark: MarkItem, selected: Bool = false, action: (() -> Void)? = nil) { self.init(mark: mark, selected: selected, action: action) { EmptyView() } }
}

struct ScaleSection: View {
    let transform: Transform

    var body: some View {
        HouseSection("Scale", hanging: true) {
            if transform.estimated == true {
                Warning(text: "The scale is estimated from the camera's height, about ±10 %. Add tape measurements and lay out again for a true one.").padding(.horizontal, House.Row.inset)
            } else if transform.warning == true {
                Warning(text: "The measurements disagree by more than 3 %. Check them and lay out again.").padding(.horizontal, House.Row.inset)
            }
            HouseFact("Scale", String(format: "%.4f m per unit", transform.scale))
            if let ground = transform.ground { HouseFact("Level", ground.description) }
            if let north = transform.north { HouseFact("North", north.description) }
            ForEach(transform.residuals) { r in
                HouseFact(r.id, String(format: "%.2f m", r.meters), note: String(format: "%+.1f cm against the mean", r.residualCm) + (r.source.map { ", \($0)" } ?? "") + (abs(r.residualCm) > 5 ? ", far off" : ""))
            }
        }
    }
}

struct FilesSection: View {
    @Environment(Workspace.self) private var ws
    let record: AssetRecord

    var body: some View {
        let named = record.asset.files.filter { !$0.label.isEmpty }, others = record.asset.files.filter { $0.label.isEmpty }
        if !record.asset.files.isEmpty {
            HouseSection("Files", hanging: true) {
                HouseTextLink("Show in Finder") { ws.reveal(record.dir) }
            } content: {
                HouseStack(named, first: 8) { f in
                    RecordRow(title: f.label, line: f.path, trailing: Format.size(f.size)) { ws.openFile(record.url(f.path)) } lead: { EmptyView() }
                        .contextMenu { Button("Show in Finder") { ws.reveal(record.url(f.path)) } }
                }
                if !others.isEmpty { HouseFact("Others", "\(others.count)", note: Format.size(others.reduce(0) { $0 + $1.size })) }
            }
        }
    }
}
