@preconcurrency import House
import SwiftUI

/// A recipe the builder offers: one run kind, or a chain of kinds where each later run takes the previous one's asset.
struct Recipe: Identifiable, Hashable {
    let steps: [RunKind]
    let label: String
    let blurb: String
    let symbol: String

    var id: String { steps.map(\.rawValue).joined(separator: "+") }
    var outputLabel: String { steps.last!.outputLabel }
    var outputSymbol: String { steps.last!.outputSymbol }

    static let all: [Recipe] = [
        Recipe(steps: [.scan], label: RunKind.scan.label, blurb: RunKind.scan.blurb, symbol: RunKind.scan.symbol),
        Recipe(steps: [.extend], label: RunKind.extend.label, blurb: RunKind.extend.blurb, symbol: RunKind.extend.symbol),
        Recipe(steps: [.identify], label: RunKind.identify.label, blurb: RunKind.identify.blurb, symbol: RunKind.identify.symbol),
        Recipe(steps: [.layout], label: RunKind.layout.label, blurb: RunKind.layout.blurb, symbol: RunKind.layout.symbol),
        Recipe(steps: [.edit], label: RunKind.edit.label, blurb: RunKind.edit.blurb, symbol: RunKind.edit.symbol),
        Recipe(steps: [.scan, .identify, .layout], label: "Site plan from video",
               blurb: "Scan, identify what is where, then lay out, in one go. Add measurements now for true scale, or later for a re-solve.", symbol: "video.badge.waveform"),
        Recipe(steps: [.edit, .identify, .layout], label: "Clean up",
               blurb: "Remove what you marked, carry the inventory onto the new model, lay it out again.", symbol: "sparkles"),
    ]
    static func single(_ k: RunKind) -> Recipe { all.first { $0.steps == [k] }! }

    /// The earlier step whose output fills this slot of step `i`, if any: the latest one producing a kind the slot accepts.
    /// A "prior inventory" slot is fed by an inventory made *before* the model it will be re-lifted onto, so for the
    /// clean-up chain the identify step's prior comes from the user, not from the chain.
    func feeder(step i: Int, slot: InputSlot) -> Int? {
        guard i > 0, slot.key != "prior" else { return nil }
        return (0..<i).reversed().first { slot.accepts.contains(steps[$0].outputInputKind) }
    }

    /// The slots to fill: every step's slots except those an earlier step feeds.
    var slots: [RecipeSlot] {
        var out: [RecipeSlot] = []
        for (i, k) in steps.enumerated() {
            for s in k.slots where feeder(step: i, slot: s) == nil {
                out.append(RecipeSlot(step: i, slot: s))
            }
        }
        return out
    }
}

struct RecipeSlot: Identifiable, Hashable {
    let step: Int
    let slot: InputSlot
    var id: String { "\(step).\(slot.key)" }
}

/// Build a run: pick a recipe, drag its inputs in from the bucket of what the environment has, start.
struct NewRunSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let request: NewRunRequest

    @State private var recipe: Recipe
    @State private var filled: [String: [InputRef]] = [:]
    @State private var settings = RunSettings()
    @State private var label = ""
    @State private var showSettings = false
    @State private var busy = false

    init(request: NewRunRequest) {
        self.request = request
        _recipe = State(initialValue: Recipe.single(request.kind))
    }

    private var env: EnvironmentRecord? { ws.environment(request.envId) }

    private var complete: Bool {
        recipe.slots.allSatisfy { s in (filled[s.id]?.count ?? 0) >= s.slot.min }
    }
    private var missing: [RecipeSlot] { recipe.slots.filter { (filled[$0.id]?.count ?? 0) < $0.slot.min } }

    var body: some View {
        HouseForm(title: "New run", keep: busy ? "Starting" : "Start", canKeep: complete && !busy, width: 860, save: start, cancel: { dismiss() }) {
            HouseFormLine("Make") {
                HouseChoice(title: recipe.label) {
                    ForEach(Recipe.all) { r in Button { recipe = r } label: { Label("\(r.label), makes \(r.outputLabel == "Inventory" ? "an inventory" : "a " + r.outputLabel.prefix(1).lowercased() + r.outputLabel.dropFirst())", systemImage: r.symbol) } }
                }
                HouseWhy(text: recipe.blurb)
            }
            HStack(alignment: .top, spacing: House.Space.xl) {
                bucket.frame(width: 300)
                VStack(alignment: .leading, spacing: House.Space.md) {
                    ForEach(recipe.slots) { s in
                        SlotView(slot: s, refs: filled[s.id] ?? [], names: names, stepLabel: recipe.steps.count > 1 ? recipe.steps[s.step].label : nil,
                                 onDrop: { tokens in drop(tokens, into: s) },
                                 onRemove: { ref in filled[s.id]?.removeAll { $0 == ref } })
                    }
                    FoldedSettings {
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { _, k in
                            if recipe.steps.count > 1 { HouseListHeader(k.label) }
                            switch k {
                            case .layout: LayoutSettingsForm(settings: $settings)
                            case .identify: IdentifySettingsForm(settings: $settings)
                            case .edit: EditSettingsForm(settings: $settings)
                            case .scan, .extend: ReconstructSettingsForm(settings: $settings)
                            }
                        }
                        HouseFactField(label: "Label", prompt: "If you like", text: $label)
                    }
                    .padding(.leading, -House.Row.inset)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, House.Row.inset).padding(.top, House.Space.md)
            if !complete {
                Text("Still needs " + missing.map { $0.slot.label.prefix(1).lowercased() + $0.slot.label.dropFirst() }.joined(separator: " and ") + ".")
                    .font(.quietLine).foregroundStyle(House.Ink.quiet).padding(.horizontal, House.Row.inset).padding(.top, House.Space.sm)
            }
        }
        .task { prefill() }
        .onChange(of: recipe) { _, _ in prune() }
    }

    // MARK: the bucket: everything in the environment that a run can take

    private var bucket: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if let env {
                    if !env.recordings.isEmpty { HouseListHeader("Recordings") }
                    ForEach(env.recordings) { r in
                        let ref = InputRef(kind: r.rec.inputKind, id: r.rec.id)
                        InputChip(ref: ref, name: r.rec.name, detail: detail(r), thumbnail: r.thumbnail, usable: canPlace(ref) != nil, placed: isPlaced(ref)) { place(ref) }
                    }
                    if !env.assets.isEmpty { HouseListHeader("Assets") }
                    ForEach(env.assets.reversed()) { a in
                        let ref = InputRef(kind: a.asset.kind.inputKind, id: a.asset.id)
                        InputChip(ref: ref, name: a.asset.name, detail: Format.when(a.asset.createdAt), thumbnail: a.thumbnail, usable: canPlace(ref) != nil, placed: isPlaced(ref)) { place(ref) }
                    }
                }
            }
        }
        .frame(height: 400)
        .padding(.leading, -House.Row.inset)
    }

    private func detail(_ r: RecordingRecord) -> String {
        guard let env else { return "" }
        return RecordingRows.line(r, env) + (r.rec.isFootage && r.rec.frames.status != .done ? ", frames \(r.rec.frames.status.rawValue)" : "")
    }

    // MARK: slots

    private func names(_ ref: InputRef) -> String {
        guard let env else { return ref.id }
        return ref.kind.isAsset ? (env.asset(ref.id)?.asset.name ?? ref.id) : (env.recording(ref.id)?.rec.name ?? ref.id)
    }

    private func canPlace(_ ref: InputRef) -> RecipeSlot? {
        recipe.slots.first { s in s.slot.accepts(ref.kind) && (filled[s.id]?.count ?? 0) < s.slot.max && !(filled[s.id]?.contains(ref) ?? false) }
            ?? recipe.slots.first { s in s.slot.accepts(ref.kind) && s.slot.isSingle }
    }
    private func isPlaced(_ ref: InputRef) -> Bool { filled.values.contains { $0.contains(ref) } }

    private func place(_ ref: InputRef) {
        guard let s = canPlace(ref) else { return }
        insert(ref, into: s)
    }

    private func insert(_ ref: InputRef, into s: RecipeSlot) {
        guard s.slot.accepts(ref.kind) else { return }
        var list = filled[s.id] ?? []
        if list.contains(ref) { return }
        if s.slot.isSingle { list = [ref] } else if list.count < s.slot.max { list.append(ref) } else { return }
        filled[s.id] = list
    }

    private func drop(_ tokens: [String], into s: RecipeSlot) -> Bool {
        let refs = tokens.compactMap(InputRef.init(token:)).filter { s.slot.accepts($0.kind) }
        guard !refs.isEmpty else { return false }
        for r in refs { insert(r, into: s) }
        return true
    }

    /// Sensible starting point: the request's input, else the newest thing that fits each required slot; every
    /// measurement recording for a layout; the marks and inventory made on the chosen model.
    private func prefill() {
        guard let env else { return }
        filled = [:]
        if let id = request.inputId {
            let kind: InputKind = env.asset(id).map { $0.asset.kind.inputKind } ?? (env.recording(id)?.rec.inputKind ?? .video)
            place(InputRef(kind: kind, id: id))
        }
        fillGaps(env)
    }

    /// The model a recipe works on (its first 3D-model slot), if chosen.
    private var chosenModel: AssetRecord? {
        guard let env else { return nil }
        for s in recipe.slots where s.slot.accepts(.model3d) {
            if let ref = filled[s.id]?.first { return env.asset(ref.id) }
        }
        return nil
    }

    private func fillGaps(_ env: EnvironmentRecord) {
        for s in recipe.slots where s.slot.isRequired && (filled[s.id] ?? []).isEmpty {
            if s.slot.accepts(.model3d), let a = env.models.last { insert(InputRef(kind: .model3d, id: a.asset.id), into: s) }
            else if s.slot.accepts(.video), let r = env.videoRecordings.last { insert(InputRef(kind: .video, id: r.rec.id), into: s) }
        }
        let model = chosenModel
        for s in recipe.slots where (filled[s.id] ?? []).isEmpty {
            if s.slot.accepts(.measurements) { for m in env.measurementRecordings { insert(InputRef(kind: .measurements, id: m.rec.id), into: s) } }
            guard s.slot.accepts(.marks), let model else { continue }
            if s.slot.key == "prior" {
                // a lone identify re-lifts a prior inventory only when the model is an edit of one that has an inventory
                if model.asset.derivedFrom != nil, let inv = env.inventory(for: model) { insert(InputRef(kind: .marks, id: inv.rec.id), into: s) }
            } else {
                // every marks recording on this model's frame: your marks and the newest generated inventory
                for m in env.humanMarks(for: model) { insert(InputRef(kind: .marks, id: m.rec.id), into: s) }
                if let inv = env.inventory(for: model) { insert(InputRef(kind: .marks, id: inv.rec.id), into: s) }
            }
        }
    }

    /// After switching recipe: keep what still fits, drop the rest, then fill the gaps.
    private func prune() {
        let old = filled.values.flatMap { $0 }
        filled = [:]
        for ref in old { place(ref) }
        if let env { fillGaps(env) }
    }

    private func start() {
        busy = true
        var steps: [RunStep] = []
        for (i, k) in recipe.steps.enumerated() {
            var inputs: [String: [String]] = [:]
            var refs: [String: Int] = [:]
            for s in k.slots {
                if let j = recipe.feeder(step: i, slot: s) { refs[s.key] = j }
                else if let rs = recipe.slots.first(where: { $0.step == i && $0.slot.key == s.key }) { inputs[s.key] = (filled[rs.id] ?? []).map(\.id) }
            }
            steps.append(RunStep(kind: k, inputs: inputs, settings: settings, label: label, refs: refs))
        }
        Task {
            let ok = await ws.createRuns(env: request.envId, steps: steps)
            busy = false
            if ok { dismiss() }
        }
    }
}

/// A thing in the bucket: dragged onto a slot or clicked into one, dimmed when what is being made has no use for it.
struct InputChip: View {
    let ref: InputRef
    let name: String
    let detail: String
    let thumbnail: URL?
    let usable: Bool
    let placed: Bool
    let action: () -> Void

    var body: some View {
        RecordRow(title: name, line: detail, action: action) { RowPicture(url: thumbnail, symbol: ref.kind.symbol) }
            .overlay(alignment: .trailing) { if placed { Image(systemName: "checkmark").font(.system(size: House.Face.caption, weight: .medium)).foregroundStyle(House.Ink.text).padding(.trailing, House.Row.inset) } }
            .opacity(usable || placed ? 1 : 0.4)
            .draggable(ref.token)
            .help(placed ? "Placed" : usable ? "Drag it onto a slot, or click to place it" : "There is no use for it here")
    }
}

/// What a run takes, and where it is dropped: a heading, and under it what was placed.
struct SlotView: View {
    let slot: RecipeSlot
    let refs: [InputRef]
    let names: (InputRef) -> String
    let stepLabel: String?
    let onDrop: ([String]) -> Bool
    let onRemove: (InputRef) -> Void
    @State private var over = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous)
        VStack(alignment: .leading, spacing: House.Space.xs) {
            HStack(spacing: House.Space.sm) {
                Text(slot.slot.label).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(House.Ink.selected)
                Text([slot.slot.isRequired ? nil : "if you like", stepLabel.map { "for \($0.lowercased())" }].compactMap { $0 }.joined(separator: ", ")).font(.quietLine).foregroundStyle(House.Ink.quiet)
            }
            VStack(alignment: .leading, spacing: 0) {
                if refs.isEmpty {
                    Text("Drop " + slot.slot.accepts.map { $0.label.lowercased() }.joined(separator: " or ") + " here").font(.line).foregroundStyle(House.Ink.quiet).frame(height: House.Page.fact)
                }
                ForEach(refs) { r in
                    HStack(spacing: House.Space.sm) {
                        HouseIcon(name: r.kind.symbol)
                        Text(names(r)).font(.line).foregroundStyle(House.Ink.selected).lineLimit(1)
                        Spacer(minLength: 0)
                        RemoveButton(help: "Take it out") { onRemove(r) }
                    }
                    .frame(height: House.Page.fact)
                }
            }
            .padding(.horizontal, House.Space.md).padding(.vertical, House.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(over ? House.Ink.selectedFill : House.Ink.tagFill))
        }
        .dropDestination(for: String.self) { tokens, _ in onDrop(tokens) } isTargeted: { over = $0 }
    }
}
