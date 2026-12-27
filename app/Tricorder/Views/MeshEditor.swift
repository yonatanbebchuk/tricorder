@preconcurrency import House
import SceneKit
import SwiftUI
import simd

/// The model whole, to mark: it fills the page; a click lands a dot on the surface, dots join into lines or close
/// into polygons, a class names them. Entities from the model's inventory are drawn as proposals you can accept, reject or
/// remove; two clicks plus the taped metres make a measurement; `remove` and `patch` marks drive the edit run.
/// Points are stored in the model's own frame: the preview USDZ was exported with the levelled transform and Blender's
/// axis conversion, so a SceneKit world point p is levelled (p.x, -p.z, p.y) and model = inverse(levelled) · that.
struct MeshEditorView: View {
    @Environment(Workspace.self) private var ws
    let env: EnvironmentRecord
    let record: AssetRecord
    var initialRecording: String? = nil

    /// What a right-click offers, where it happened.
    struct Action: Identifiable {
        let id = UUID()
        let point: SIMD3<Double>      // model frame
        let screen: CGPoint
        let hit: Bool                 // on the mesh, or in a hole (projected onto the ground plane)
        let entity: MarkItem?
        let editMark: MarkItem?
    }

    enum Tool: String, CaseIterable, Identifiable {
        case select, element, edit, measure
        var id: String { rawValue }
        var label: String { switch self { case .select: "Select"; case .element: "Mark"; case .edit: "Edit"; case .measure: "Measure" } }
        var symbol: String { switch self { case .select: "cursorarrow"; case .element: "pencil.and.outline"; case .edit: "scissors"; case .measure: "ruler" } }
    }

    @State private var tool: Tool = .select
    @State private var cls = "area"
    @State private var editCls = "remove"
    @State private var material = "grass"
    @State private var shape = "polygon"
    @State private var name = ""
    @State private var note = ""
    @State private var text = ""
    @State private var meters = ""
    @State private var current: [SIMD3<Double>] = []          // the points being placed, model frame
    @State private var marks: [MarkItem] = []
    @State private var marksRecordingId: String?
    @State private var measureRecordingId: String?
    @State private var selectedEntity: String?
    @State private var selectedMark: String?
    @State private var showEntities = true
    @State private var showMarks = true
    @State private var status = ""
    @State private var resetToken = 0
    @State private var action: Action?
    @State private var startingEdit = false

    private var inventory: RecordingRecord? { env.inventory(for: record) }
    /// The entities the inventory proposes, as marks items (each stands for one entity).
    private var entities: [MarkItem] { inventory?.rec.marks ?? [] }
    private var humanRecordings: [RecordingRecord] { env.humanMarks(for: record) }
    private var levelled: simd_double4x4 {
        guard let m = record.levelled, m.count == 4 else { return matrix_identity_double4x4 }
        return simd_double4x4(rows: m.map { SIMD4<Double>($0[0], $0[1], $0[2], $0[3]) })
    }
    private var marksRecording: RecordingRecord? { marksRecordingId.flatMap { env.recording($0) } }
    private var entityStates: [String: String] {           // entity id -> accepted | rejected | removed
        var d: [String: String] = [:]
        for m in marks {
            guard let e = m.entity else { continue }
            if m.isEdit && m.cls == "remove" { d[e] = "removed" } else if m.reject == true { d[e] = "rejected" } else if d[e] == nil { d[e] = "accepted" }
        }
        return d
    }

    var body: some View {
        HStack(spacing: 0) {
            viewer
            Rectangle().fill(House.Ink.hairline).frame(width: 1)
            panel.frame(width: 320)
        }
        .housePageControls {
            HouseBarChoice(selection: $tool, options: Tool.allCases.map { HouseBarOption($0, icon: $0.symbol, help: $0.label) })
            if !entities.isEmpty { HouseBarButton(icon: "tag", help: "The inventory's outlines", active: showEntities) { showEntities.toggle() } }
            HouseBarButton(icon: "pencil.and.outline", help: "Your marks", active: showMarks) { showMarks.toggle() }
            HouseBarButton(icon: "scope", help: "Back to the whole of it") { resetToken += 1 }
        }
        .onChange(of: tool) { _, _ in current = [] }
        .task(id: record.id) { adoptExistingMarks() }
    }

    private func entityId(_ e: MarkItem) -> String { e.entity ?? e.id }

    // MARK: the 3D view with overlays

    private var viewer: some View {
        ZStack(alignment: .bottomLeading) {
            if let preview = record.preview {
                EditableModelView(url: preview, overlays: overlays, resetToken: resetToken, onPick: { world in picked(world) },
                                  onContext: { world, screen, hit in contextClicked(world, at: screen, hit: hit) })
                if let a = action { actionCard(a) }
            } else {
                HouseEmpty("There is no preview of this model. Running its scan again makes one.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: House.Space.sm) {
                Text(hint).font(.quietLine).foregroundStyle(House.Ink.text)
                if !current.isEmpty {
                    if tool != .measure, current.count >= minPoints {
                        HouseWordButton(shape == "polygon" || tool == .edit ? "Close it" : "Finish", strong: true) { finishMark() }
                    }
                    HouseTextLink("Take back a point") { _ = current.popLast() }
                    HouseTextLink("Cancel") { current = [] }
                }
            }
            .padding(.horizontal, House.Space.md).frame(minHeight: House.Row.height)
            .background(House.Ink.windowGround, in: RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous).strokeBorder(House.Ink.hairline))
            .padding(House.Space.md)
        }
        .background(House.Ink.windowGround)
    }

    private var minPoints: Int { tool == .edit || shape == "polygon" ? 3 : shape == "line" ? 2 : 1 }

    // MARK: right-click: what to do here

    private func contextClicked(_ world: SIMD3<Float>, at screen: CGPoint, hit: Bool) {
        let p = toModel(world)
        let e = hit ? entityAt(p) : nil
        let em = editMarkAt(p)
        action = Action(point: p, screen: screen, hit: hit, entity: e, editMark: em)
    }

    /// A person's edit polygon containing the point.
    private func editMarkAt(_ p: SIMD3<Double>) -> MarkItem? {
        let q = levelledXY(p)
        return marks.first { m in
            guard m.isEdit, m.points.count >= 3 else { return false }
            return Self.inside(q, m.points.compactMap { $0.count >= 3 ? levelledXY(SIMD3<Double>($0[0], $0[1], $0[2])) : nil })
        }
    }

    /// What a thing is and how big, in one quiet line.
    private func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

    private func actionCard(_ a: Action) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let e = a.entity {
                cardHead(e.displayName, line([e.cls, e.material, e.areaM2.map { String(format: "%.1f m²", $0) }]))
                HouseTextLink("Accept") { acceptEntity(e); action = nil }
                HouseTextLink("Reject") { acceptEntity(e, reject: true); action = nil }
                HouseTextLink("Mark for removal") { removeEntity(e); action = nil }
                HouseTextLink("Remove it now") { action = nil; runEdit(after: removal(of: e)) }
            } else if let m = a.editMark {
                cardHead(m.displayName, m.cls == "remove" ? "to be removed" : "to be patched")
                HouseTextLink("Run the edit now") { action = nil; runEdit() }
                HouseTextLink("Delete the mark") { delete(m); action = nil }
            } else {
                cardHead(a.hit ? "The ground" : "A hole", a.hit ? "nothing is named here" : "the point is on the ground's plane")
                HouseTextLink("Patch here") { let m = patch(at: a.point); action = nil; Task { await save(marks + [m]) } }
                HouseTextLink("Patch here now") { action = nil; runEdit(after: marks + [patch(at: a.point)]) }
                HouseTextLink("Outline what to remove") { tool = .edit; editCls = "remove"; action = nil; Task { current = [a.point] } }   // after the tool's change has cleared the points
            }
            HouseTextLink("Cancel") { action = nil }
        }
        .padding(House.Space.md)
        .frame(width: 230, alignment: .leading)
        .background(House.Ink.windowGround, in: RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous).strokeBorder(House.Ink.hairline))
        .position(x: a.screen.x + 125, y: a.screen.y + 90)
    }

    private func cardHead(_ title: String, _ under: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(House.Ink.selected).lineLimit(1)
            Text(under).font(.quietLine).foregroundStyle(House.Ink.quiet)
        }
        .padding(.horizontal, House.Space.xs).padding(.bottom, House.Space.xs)
    }

    private func patch(at p: SIMD3<Double>) -> MarkItem {
        MarkItem(id: "p\(Int(Date().timeIntervalSince1970))", role: "edit", cls: "patch", shape: "point", points: [[p.x, p.y, p.z]],
                 name: "patch here", text: text.isEmpty ? nil : text, at: Format.now())
    }

    /// An edit run on this model with every marks recording on its frame (your marks and the inventory), once the marks
    /// it is to follow are saved.
    private func runEdit(after items: [MarkItem]? = nil) {
        guard !startingEdit else { return }
        startingEdit = true
        Task {
            if let items { await save(items) }
            await ws.refresh()
            let env = ws.environment(self.env.id) ?? self.env
            var ids = env.humanMarks(for: record).map(\.rec.id)
            if let own = marksRecordingId, !ids.contains(own) { ids.append(own) }
            if let inv = env.inventory(for: record) { ids.append(inv.rec.id) }
            let step = RunStep(kind: .edit, inputs: ["asset": [record.asset.id], "marks": ids], settings: RunSettings(), label: "from the model")
            _ = await ws.createRuns(env: env.id, steps: [step])
            startingEdit = false
        }
    }

    private var hint: String {
        let points = current.isEmpty ? "" : ", " + Format.count(current.count, "point")
        switch tool {
        case .select: return status.isEmpty ? "Click a thing to choose it" : status
        case .element: return "Mark \(cls == "area" ? material : cls)" + points
        case .edit: return "Outline what to \(editCls)" + points
        case .measure: return current.isEmpty ? "Click the first end" : current.count == 1 ? "Now the other end" : "Type what the tape said"
        }
    }

    /// Everything drawn over the mesh: entity outlines (proposals), saved marks, the points being placed.
    private var overlays: [Overlay] {
        var out: [Overlay] = []
        let states = entityStates
        if showEntities {
            for e in entities where states[entityId(e)] != "rejected" && states[entityId(e)] != "removed" {
                let pts = e.points.compactMap { $0.count >= 3 ? SIMD3<Double>($0[0], $0[1], $0[2]) : nil }
                guard !pts.isEmpty else { continue }
                let on = entityId(e) == selectedEntity
                out.append(Overlay(id: "e:\(entityId(e))", points: pts.map(toScene), closed: e.shape == "polygon",
                                   color: Overlay.color(e.color ?? Overlay.palette(e.cls, e.material)),
                                   alpha: on ? 1 : (states[entityId(e)] == "accepted" ? 0.9 : 0.55), dots: on, lift: 0.015, label: e.displayName))
            }
        }
        if showMarks {
            for m in marks where m.entity == nil || m.isEdit {
                let pts = m.points.compactMap { $0.count >= 3 ? SIMD3<Double>($0[0], $0[1], $0[2]) : nil }
                guard !pts.isEmpty else { continue }
                let color = m.isEdit ? (m.cls == "remove" ? Overlay.color("#b9452c") : Overlay.color("#4a90c8")) : Overlay.color(Overlay.palette(m.cls, m.material))
                out.append(Overlay(id: "m:\(m.id)", points: pts.map(toScene), closed: m.shape == "polygon" && pts.count >= 3, color: color,
                                   alpha: m.id == selectedMark ? 1 : 0.9, dots: true, lift: 0.03, label: m.displayName))
            }
        }
        if !current.isEmpty {
            out.append(Overlay(id: "current", points: current.map(toScene), closed: false, color: NSColor(PlanInk.measured), alpha: 1, dots: true, lift: 0.04, label: nil))
        }
        return out
    }

    // MARK: coordinates

    private func toModel(_ world: SIMD3<Float>) -> SIMD3<Double> {
        let lev = SIMD4<Double>(Double(world.x), Double(-world.z), Double(world.y), 1)
        let m = levelled.inverse * lev
        return SIMD3<Double>(m.x, m.y, m.z)
    }

    private func toScene(_ model: SIMD3<Double>) -> SIMD3<Float> {
        let l = levelled * SIMD4<Double>(model.x, model.y, model.z, 1)
        return SIMD3<Float>(Float(l.x), Float(l.z), Float(-l.y))
    }

    private func levelledXY(_ model: SIMD3<Double>) -> SIMD2<Double> {
        let l = levelled * SIMD4<Double>(model.x, model.y, model.z, 1)
        return SIMD2<Double>(l.x, l.y)
    }

    // MARK: picking

    private func picked(_ world: SIMD3<Float>) {
        let p = toModel(world)
        switch tool {
        case .select:
            selectedEntity = entityAt(p).map(entityId)
            status = selectedEntity.flatMap { id in entities.first { entityId($0) == id } }?.displayName ?? ""
        case .element, .edit:
            if shape == "point" && tool == .element { current = [p]; finishMark() } else { current.append(p) }
        case .measure:
            if current.count >= 2 { current = [p] } else { current.append(p) }
        }
    }

    /// The smallest entity whose footprint (levelled XY) contains the point.
    private func entityAt(_ p: SIMD3<Double>) -> MarkItem? {
        let q = levelledXY(p)
        let states = entityStates
        var best: (MarkItem, Double)?
        for e in entities where states[entityId(e)] != "rejected" && states[entityId(e)] != "removed" {
            let ring = e.points.compactMap { $0.count >= 3 ? levelledXY(SIMD3<Double>($0[0], $0[1], $0[2])) : nil }
            guard ring.count >= 2 else { continue }
            let hit: Bool
            let area: Double
            if e.shape == "polygon", ring.count >= 3 {
                hit = Self.inside(q, ring); area = abs(Self.area(ring))
            } else {
                hit = Self.distance(q, segment: ring) < 0.25; area = 0.05
            }
            if hit, best == nil || area < best!.1 { best = (e, area) }
        }
        return best?.0
    }

    static func inside(_ p: SIMD2<Double>, _ poly: [SIMD2<Double>]) -> Bool {
        var c = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            if (poly[i].y > p.y) != (poly[j].y > p.y), p.x < (poly[j].x - poly[i].x) * (p.y - poly[i].y) / (poly[j].y - poly[i].y) + poly[i].x { c.toggle() }
            j = i
        }
        return c
    }
    static func area(_ poly: [SIMD2<Double>]) -> Double {
        var a = 0.0
        for i in 0..<poly.count { let j = (i + 1) % poly.count; a += poly[i].x * poly[j].y - poly[j].x * poly[i].y }
        return a / 2
    }
    static func distance(_ p: SIMD2<Double>, segment: [SIMD2<Double>]) -> Double {
        var best = Double.infinity
        for i in 0..<(segment.count - 1) {
            let a = segment[i], b = segment[i + 1], ab = b - a
            let t = max(0, min(1, simd_dot(p - a, ab) / max(simd_dot(ab, ab), 1e-12)))
            best = min(best, simd_length(p - (a + ab * t)))
        }
        return best
    }

    // MARK: marks

    private func finishMark() {
        guard current.count >= minPoints else { return }
        let isEdit = tool == .edit
        let item = MarkItem(id: "k\(Int(Date().timeIntervalSince1970))", role: isEdit ? "edit" : "element", cls: isEdit ? editCls : cls,
                            shape: isEdit ? "polygon" : shape, points: current.map { [$0.x, $0.y, $0.z] },
                            name: name.isEmpty ? nil : name, note: note.isEmpty ? nil : note,
                            material: (!isEdit && cls == "area") ? material : nil, text: isEdit && editCls == "patch" ? text : nil,
                            at: Format.now())
        current = []
        name = ""
        Task { await save(marks + [item]) }
    }

    private func acceptEntity(_ e: MarkItem, reject: Bool = false) {
        let eid = entityId(e)
        let item = MarkItem(id: "a-\(eid)", role: "element", cls: MarkItem.elementClasses.contains(e.cls) ? e.cls : "object", shape: e.shape,
                            points: e.points, name: e.name, material: e.material, entity: eid, source: "accepted", reject: reject ? true : nil, at: Format.now())
        Task { await save(marks.filter { $0.entity != eid || $0.isEdit } + [item]) }
    }

    private func removal(of e: MarkItem) -> [MarkItem] {
        let eid = entityId(e)
        let item = MarkItem(id: "r-\(eid)", role: "edit", cls: "remove", shape: e.shape, points: e.points, name: e.name, entity: eid, at: Format.now())
        return marks.filter { !($0.entity == eid && $0.isEdit) } + [item]
    }

    private func removeEntity(_ e: MarkItem) { Task { await save(removal(of: e)) } }

    private func delete(_ m: MarkItem) { Task { await save(marks.filter { $0.id != m.id }) } }

    private func save(_ items: [MarkItem]) async {
        marks = items
        if let r = marksRecording {
            await ws.saveMarks(r, items: items)
        } else if let id = await ws.createMarksRecording(env: env.id, name: "Marks on \(record.asset.name)", model: record.asset.id, items: items, open: false) {
            marksRecordingId = id
        }
        status = Format.count(items.count, "mark") + " saved"
    }

    /// Continue the given marks recording, else the newest of your own on this model's frame, if there is one.
    private func adoptExistingMarks() {
        if marksRecordingId == nil, let wanted = initialRecording, let r = env.recording(wanted), r.isMarks, !r.isGenerated {
            marksRecordingId = r.rec.id
        }
        if marksRecordingId == nil, let r = humanRecordings.last {
            marksRecordingId = r.rec.id
        }
        marks = marksRecording?.rec.marks ?? []
    }

    private func switchRecording(to id: String?) {
        marksRecordingId = id
        marks = id.flatMap { env.recording($0) }?.rec.marks ?? []
        selectedMark = nil
    }

    // MARK: measurements

    private var typed: Double? { Double(meters.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil } }

    private func addMeasurement() {
        guard current.count == 2, let m = typed else { return }
        let item = MeasurementItem(id: "m\(Int(Date().timeIntervalSince1970))", model: record.asset.id, a3d: [current[0].x, current[0].y, current[0].z],
                                   b3d: [current[1].x, current[1].y, current[1].z], meters: m, note: note.isEmpty ? nil : note, at: Format.now())
        current = []
        meters = ""
        Task {
            if let id = measureRecordingId, let r = env.recording(id) {
                await ws.saveMeasurements(r, items: r.rec.items + [item], north: r.rec.north)
            } else if let r = env.measurementRecordings.last {
                measureRecordingId = r.rec.id
                await ws.saveMeasurements(r, items: r.rec.items + [item], north: r.rec.north)
            } else {
                _ = await ws.createMeasurementRecording(env: env.id, name: "Mesh measurements", items: [item], north: nil)
                measureRecordingId = env.measurementRecordings.last?.rec.id
            }
            status = "Length saved"
        }
    }

    // MARK: the side panel

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: House.Space.xl) {
                toolBox
                if !entities.isEmpty { entityList }
                markList
            }
            .padding(House.Space.lg)
        }
        .background(House.Ink.windowGround)
    }

    /// The words of a choice as a form's line, for the lists of classes and materials.
    private func words(_ list: [String]) -> [(String, String)] { list.map { ($0, $0.prefix(1).uppercased() + $0.dropFirst()) } }

    @ViewBuilder private var toolBox: some View {
        switch tool {
        case .select:
            if let id = selectedEntity, let e = entities.first(where: { entityId($0) == id }) { entityCard(e) }
        case .element:
            HouseSection("Mark", why: "Click the model at each corner. Walls and fences are lines along their foot; areas and stairs are closed.") {
                VStack(alignment: .leading, spacing: 0) {
                    ChoiceLine("Kind", $cls, words(MarkItem.elementClasses))
                    if cls == "area" { ChoiceLine("Material", $material, words(MarkItem.materials)) }
                    ChoiceLine("Shape", $shape, [("polygon", "Closed"), ("line", "A line"), ("point", "A point")])
                    HouseFactField(label: "Name", prompt: cls == "area" ? "Sand pit" : cls == "fence" ? "Back fence" : "If you like", text: $name)
                    HouseFactField(label: "Note", text: $note)
                }
                .padding(.horizontal, -House.Row.inset)
            }
        case .edit:
            HouseSection("Edit", why: "Outline a thing roughly to remove it: the edit grows to the whole of what is under the outline. Outline a hole to patch it: it is filled on the ground around it.") {
                VStack(alignment: .leading, spacing: 0) {
                    ChoiceLine("Do", $editCls, [("remove", "Remove it"), ("patch", "Patch it")])
                    HouseFactField(label: "Name", prompt: editCls == "remove" ? "The bike" : "Hole in the lawn", text: $name)
                    if editCls == "patch" { HouseFactField(label: "Fill with", prompt: "Lawn", text: $text) }
                }
                .padding(.horizontal, -House.Row.inset)
            }
        case .measure:
            HouseSection("Measure", why: "Click the two ends on the model and type what the tape said. Every plan of this model uses it.") {
                VStack(alignment: .leading, spacing: 0) {
                    HouseFactField(label: "Metres", text: $meters, submit: addMeasurement)
                    HouseFactField(label: "Note", prompt: "Patio's edge", text: $note)
                    HouseWordButton("Add", strong: true) { addMeasurement() }.disabled(current.count < 2 || typed == nil)
                        .padding(.horizontal, House.Row.inset).padding(.top, House.Space.sm)
                }
                .padding(.horizontal, -House.Row.inset)
            }
        }
    }

    private func entityCard(_ e: MarkItem) -> some View {
        let state = entityStates[entityId(e)]
        return VStack(alignment: .leading, spacing: House.Space.xs) {
            HStack(spacing: House.Space.sm) {
                Text(e.displayName).font(House.Face.display(House.Face.otherName)).foregroundStyle(House.Ink.selected).lineLimit(2)
                if let state { HouseLabel(text: state, dot: state == "accepted" ? House.Tint.good : House.Ink.quiet) }
            }
            Text(line([e.cls, e.material, e.areaM2.map { String(format: "%.1f m²", $0) }, e.heightM.map { String(format: "%.2f m tall", $0) },
                       e.confidence.map { String(format: "%.0f %% sure", $0 * 100) }, e.frames.map { "seen in " + Format.count($0, "frame") }]))
                .font(.quietLine).foregroundStyle(House.Ink.quiet)
            if let d = e.note, !d.isEmpty { Text(d).font(.quietLine).foregroundStyle(House.Ink.text) }
            HStack(spacing: House.Space.sm) {
                HouseWordButton("Accept", strong: true) { acceptEntity(e) }.disabled(state == "accepted")
                HouseWordButton("Reject") { acceptEntity(e, reject: true) }.disabled(state == "rejected")
                HouseWordButton("Remove", help: "Mark it for the edit to cut out") { removeEntity(e) }.disabled(state == "removed")
            }
            .padding(.top, House.Space.xs)
        }
    }

    private var entityList: some View {
        let states = entityStates
        return HouseSection("Inventory", hanging: true) {
            HouseStack(entities, first: 12) { e in
                MarkRow(mark: e, selected: entityId(e) == selectedEntity, action: { selectedEntity = entityId(e); tool = .select }) {
                    if let st = states[entityId(e)] {
                        Image(systemName: st == "accepted" ? "checkmark" : st == "rejected" ? "xmark" : "scissors")
                            .font(.system(size: House.Face.caption, weight: .medium)).foregroundStyle(House.Ink.quiet).help(st)
                    }
                }
            }
        }
    }

    private var markList: some View {
        HouseSection("Your marks", hanging: true) {
            HouseChoice(title: marksRecording?.rec.name ?? "New") {
                ForEach(humanRecordings) { r in Button(r.rec.name) { switchRecording(to: r.rec.id) } }
                Divider()
                Button("New marks") { switchRecording(to: nil) }
                if let r = marksRecording { Button("Open their page") { ws.open(.recording(env.id, r.rec.id)) } }
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if marks.isEmpty { HouseEmpty("None yet. They are kept as you make them.").padding(.horizontal, House.Row.inset) }
                ForEach(marks) { m in
                    MarkRow(mark: m, selected: m.id == selectedMark, action: { selectedMark = selectedMark == m.id ? nil : m.id }) { RemoveButton { delete(m) } }
                }
                if marks.contains(where: \.isEdit) {
                    HouseWordButton(startingEdit ? "Starting" : "Run the edit", strong: true) { runEdit() }.disabled(startingEdit)
                        .padding(.horizontal, House.Row.inset).padding(.top, House.Space.sm)
                }
            }
        }
    }
}

// MARK: - overlays and the clickable SceneKit view

/// One thing drawn over the mesh: a polyline (closed or not) with optional dots, in SceneKit world coordinates.
struct Overlay: Hashable, Identifiable {
    let id: String
    let points: [SIMD3<Float>]
    let closed: Bool
    let color: NSColor
    let alpha: CGFloat
    let dots: Bool
    let lift: Float
    let label: String?

    static let palette: [String: String] = ["grass": "#6fa24a", "brick": "#b24c3c", "sand": "#dec07a", "gravel": "#9a9a96", "concrete": "#bdbdb8",
                                            "deck": "#a06e46", "garden": "#7a5637", "soil": "#7a5637", "tiles": "#c9b7a0", "stone": "#8f8a80",
                                            "asphalt": "#555555", "other": "#aaaaaa", "wall": "#3c3c3c", "fence": "#8c6a3c", "window": "#4a90c8",
                                            "door": "#c98a2a", "stairs": "#6d5aa8", "tree": "#2f6b3a", "bush": "#4f8f4a", "object": "#d97757"]
    static func palette(_ cls: String, _ material: String?) -> String {
        cls == "area" ? (palette[material ?? "other"] ?? "#aaaaaa") : (palette[cls] ?? "#d97757")
    }
    static func color(_ hex: String) -> NSColor {
        var h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        let v = UInt32(h, radix: 16) ?? 0xd97757
        return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    /// A mark's own colour on a list: its kind's, or what an edit does.
    static func swiftColor(_ m: MarkItem) -> Color {
        Color(hex: m.isEdit ? (m.cls == "remove" ? "#b9452c" : "#4a90c8") : m.color ?? palette(m.cls, m.material))
    }

    /// The overlays for a set of marks on a model, given the matrix its preview was exported with (model → levelled).
    /// Generated items (an inventory) are drawn thinner and unlabelled; a person's marks carry their names; edits are red or blue.
    static func overlays(marks: [MarkItem], levelled: [[Double]]?, generated: Bool, prefix: String) -> [Overlay] {
        var L = matrix_identity_double4x4
        if let m = levelled, m.count == 4 { L = simd_double4x4(rows: m.map { SIMD4<Double>($0[0], $0[1], $0[2], $0[3]) }) }
        func scene(_ p: [Double]) -> SIMD3<Float> {
            let l = L * SIMD4<Double>(p[0], p[1], p[2], 1)
            return SIMD3<Float>(Float(l.x), Float(l.z), Float(-l.y))
        }
        var out: [Overlay] = []
        for m in marks {
            let pts = m.points.filter { $0.count >= 3 }
            guard !pts.isEmpty else { continue }
            let color = m.isEdit ? Overlay.color(m.cls == "remove" ? "#b9452c" : "#4a90c8") : Overlay.color(m.color ?? Overlay.palette(m.cls, m.material))
            out.append(Overlay(id: "\(prefix)\(m.id)", points: pts.map(scene), closed: m.shape == "polygon" && pts.count >= 3, color: color,
                               alpha: generated ? 0.75 : 0.95, dots: !generated && pts.count < 3, lift: generated ? 0.015 : 0.03,
                               label: generated ? nil : (m.reject == true ? "✗ " + m.displayName : m.displayName)))
        }
        return out
    }
}

/// The orbitable viewer with a click that lands on the mesh and an overlay layer rebuilt when the overlays change.
struct EditableModelView: NSViewRepresentable {
    let url: URL
    let overlays: [Overlay]
    var resetToken = 0
    var interactive = true
    let onPick: (SIMD3<Float>) -> Void
    /// A right-click: the world point (on the mesh, else on the ground plane y = 0), where on screen (SwiftUI coordinates,
    /// origin top-left), and whether the mesh was hit.
    var onContext: ((SIMD3<Float>, CGPoint, Bool) -> Void)? = nil

    @MainActor final class Coordinator: NSObject {
        var onPick: (SIMD3<Float>) -> Void
        var onContext: ((SIMD3<Float>, CGPoint, Bool) -> Void)?
        var overlayNode = SCNNode()
        var overlayHash = 0
        var home: SCNMatrix4?
        var token = 0
        var loadedKey = ""
        init(onPick: @escaping (SIMD3<Float>) -> Void) { self.onPick = onPick }

        private func hit(_ v: SCNView, _ p: CGPoint) -> SIMD3<Float>? {
            let hits = v.hitTest(p, options: [.searchMode: NSNumber(value: SCNHitTestSearchMode.closest.rawValue),
                                              .categoryBitMask: NSNumber(value: 1), .ignoreHiddenNodes: true])
            guard let h = hits.first else { return nil }
            let w = h.worldCoordinates
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }

        /// Where the click ray meets the ground plane (levelled z = 0 is SceneKit y = 0).
        private func ground(_ v: SCNView, _ p: CGPoint) -> SIMD3<Float>? {
            let a = v.unprojectPoint(SCNVector3(p.x, p.y, 0)), b = v.unprojectPoint(SCNVector3(p.x, p.y, 1))
            let d = SIMD3<Float>(Float(b.x - a.x), Float(b.y - a.y), Float(b.z - a.z))
            guard abs(d.y) > 1e-6 else { return nil }
            let t = -Float(a.y) / d.y
            guard t > 0 else { return nil }
            return SIMD3<Float>(Float(a.x), Float(a.y), Float(a.z)) + d * t
        }

        @objc func click(_ g: NSClickGestureRecognizer) {
            guard let v = g.view as? SCNView, let w = hit(v, g.location(in: v)) else { return }
            onPick(w)
        }

        @objc func rightClick(_ g: NSClickGestureRecognizer) {
            guard let v = g.view as? SCNView, let onContext else { return }
            let p = g.location(in: v)
            let screen = CGPoint(x: p.x, y: v.bounds.height - p.y)
            if let w = hit(v, p) { onContext(w, screen, true) } else if let w = ground(v, p) { onContext(w, screen, false) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling2X
        v.backgroundColor = .clear
        v.rendersContinuously = false
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        if interactive {
            let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click(_:)))
            click.numberOfClicksRequired = 1
            v.addGestureRecognizer(click)
            let right = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rightClick(_:)))
            right.buttonMask = 0x2
            v.addGestureRecognizer(right)
        }
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.onContext = onContext
        let key = SceneCache.key(url)
        if context.coordinator.loadedKey != key {
            context.coordinator.loadedKey = key
            Task { @MainActor in
                guard let scene = await SceneCache.scene(for: url) else { return }
                scene.rootNode.enumerateHierarchy { node, _ in if node.geometry != nil { node.categoryBitMask = 1 } }
                v.scene = scene
                v.pointOfView = scene.rootNode.childNode(withName: "PreviewCamera", recursively: false)
                context.coordinator.home = v.pointOfView?.transform
                context.coordinator.overlayNode.removeFromParentNode()
                scene.rootNode.childNodes.filter { $0.name == "overlay" }.forEach { $0.removeFromParentNode() }
                context.coordinator.overlayNode = SCNNode()
                context.coordinator.overlayNode.name = "overlay"
                context.coordinator.overlayNode.categoryBitMask = 2
                scene.rootNode.addChildNode(context.coordinator.overlayNode)
                context.coordinator.overlayHash = 0
                rebuildOverlays(v, context)
            }
        } else {
            rebuildOverlays(v, context)
        }
        if context.coordinator.token != resetToken, let home = context.coordinator.home, let cam = v.pointOfView {
            context.coordinator.token = resetToken
            SCNTransaction.begin(); SCNTransaction.animationDuration = 0.5; cam.transform = home; SCNTransaction.commit()
        }
    }

    private func rebuildOverlays(_ v: SCNView, _ context: Context) {
        var hasher = Hasher()
        hasher.combine(overlays)
        let h = hasher.finalize()
        guard h != context.coordinator.overlayHash, v.scene != nil else { return }
        context.coordinator.overlayHash = h
        let root = context.coordinator.overlayNode
        root.childNodes.forEach { $0.removeFromParentNode() }
        let extent = (v.scene?.rootNode.boundingSphere.radius).map { Float($0) } ?? 10
        let dotRadius = CGFloat(max(0.02, extent * 0.004))
        for o in overlays {
            let pts = o.points.map { SCNVector3($0.x, $0.y + o.lift, $0.z) }
            guard !pts.isEmpty else { continue }
            if pts.count >= 2 {
                var idx: [Int32] = []
                for i in 0..<(pts.count - 1) { idx += [Int32(i), Int32(i + 1)] }
                if o.closed && pts.count >= 3 { idx += [Int32(pts.count - 1), 0] }
                let src = SCNGeometrySource(vertices: pts)
                let el = SCNGeometryElement(indices: idx, primitiveType: .line)
                let g = SCNGeometry(sources: [src], elements: [el])
                let m = SCNMaterial()
                m.diffuse.contents = o.color.withAlphaComponent(o.alpha)
                m.emission.contents = o.color.withAlphaComponent(o.alpha)
                m.lightingModel = .constant
                m.readsFromDepthBuffer = false
                g.materials = [m]
                let n = SCNNode(geometry: g)
                n.categoryBitMask = 2
                n.renderingOrder = 10
                root.addChildNode(n)
            }
            if o.dots || pts.count == 1 {
                for p in pts {
                    let s = SCNSphere(radius: dotRadius)
                    let m = SCNMaterial()
                    m.diffuse.contents = o.color
                    m.emission.contents = o.color.withAlphaComponent(0.6)
                    m.lightingModel = .constant
                    m.readsFromDepthBuffer = false
                    s.materials = [m]
                    let n = SCNNode(geometry: s)
                    n.position = p
                    n.categoryBitMask = 2
                    n.renderingOrder = 11
                    root.addChildNode(n)
                }
            }
            if let label = o.label, pts.count >= 1, o.alpha >= 0.9 {
                let t = SCNText(string: label, extrusionDepth: 0)
                t.font = NSFont.systemFont(ofSize: 1, weight: .medium)
                t.flatness = 0.3
                let m = SCNMaterial()
                m.diffuse.contents = o.color
                m.emission.contents = o.color
                m.lightingModel = .constant
                m.readsFromDepthBuffer = false
                t.materials = [m]
                let n = SCNNode(geometry: t)
                let c = pts.reduce(SCNVector3Zero) { SCNVector3($0.x + $1.x, $0.y + $1.y, $0.z + $1.z) }
                n.position = SCNVector3(c.x / CGFloat(pts.count), c.y / CGFloat(pts.count) + 0.1, c.z / CGFloat(pts.count))
                let sc = CGFloat(max(0.08, extent * 0.012))
                n.scale = SCNVector3(sc, sc, sc)
                n.constraints = [SCNBillboardConstraint()]
                n.categoryBitMask = 2
                n.renderingOrder = 12
                root.addChildNode(n)
            }
        }
    }

    /// The scene is kept for the next view of this model, so what was drawn over it goes with this one.
    static func dismantleNSView(_ v: SCNView, coordinator: Coordinator) {
        coordinator.overlayNode.removeFromParentNode()
        v.scene = nil
    }
}
