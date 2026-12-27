@preconcurrency import House
import SwiftUI

/// The site plan on the Mac: the drawing both apps share, and over it what to show, which outline to build on and how it
/// is turned. Outer is the boundary alone; Inner is the same with the ground parted into what it is.
struct SitePlanView: View {
    let record: AssetRecord
    let overlay: PlanOverlay

    @State private var layers: PlanLayers = ProcessInfo.processInfo.environment["TRICORDER_PLAN_MODE"] == "inner" ? [.drawing, .parts] : .drawing
    @State private var boundarySource: String
    @State private var rotation: Double

    init(record: AssetRecord, overlay: PlanOverlay) {
        self.record = record
        self.overlay = overlay
        let source = overlay.boundarySource ?? "walls"
        _boundarySource = State(initialValue: source)
        _rotation = State(initialValue: overlay.longestSideAngle(source))
    }

    private var boundary: PlanOverlay.Polygon? { overlay.outline(boundarySource) }

    private func shown(_ l: PlanLayers) -> Binding<Bool> {
        Binding(get: { layers.contains(l) }, set: { if $0 { layers.insert(l) } else { layers.remove(l) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: House.Space.sm) {
            PlanDrawing(overlay: overlay, picture: record.planImage, layers: layers, boundarySource: boundarySource, rotation: rotation)
                .frame(maxWidth: .infinity).frame(height: 620)
                .background(House.Ink.windowGround)
                .clipShape(RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous).strokeBorder(House.Ink.hairline))
            HStack(spacing: House.Space.sm) {
                if !(overlay.landuse ?? []).isEmpty {
                    HouseBarChoice(selection: shown(.parts), options: [HouseBarOption(false, "Outer"), HouseBarOption(true, "Inner")])
                }
                ShownMenu(options: [("The ground's picture", shown(.photo)), ("Grid", shown(.grid)), ("Contours", shown(.contours)), ("Boundary", shown(.boundary)),
                                    ("Lengths", shown(.dimensions)), ("Windows and doors", shown(.openings)), ("Measurements", shown(.measurements)),
                                    ("Inventory", shown(.inventory)), ("Footprint", shown(.footprint)), ("Traced walls", shown(.traced))])
                if (overlay.boundaries?.count ?? 0) >= 2 {
                    HouseChoice(title: boundarySource == "walls" ? "From the walls" : "From the footprint") {
                        Button("From the walls") { boundarySource = "walls" }
                        Button("From the footprint") { boundarySource = "footprint" }
                    }
                }
                Spacer(minLength: House.Space.sm)
                Slider(value: $rotation, in: -180...180).frame(width: 160).controlSize(.small).accessibilityLabel("Turn")
                Text(String(format: "%.1f°", rotation)).font(.figures).foregroundStyle(House.Ink.text).frame(width: 48, alignment: .trailing)
                HouseChoice(title: "Turn to") {
                    Button("The longest side") { rotation = overlay.longestSideAngle(boundarySource) }
                    Button("North up") { rotation = 0 }
                    if let b = boundary {
                        Divider()
                        ForEach(b.points.indices, id: \.self) { i in
                            let a = b.points[i], c = b.points[(i + 1) % b.points.count]
                            Button(String(format: "Side %d, %.2f m", i + 1, i < b.lengths.count ? b.lengths[i] : 0)) { rotation = atan2(c[1] - a[1], c[0] - a[0]) * 180 / .pi }
                        }
                    }
                }
            }
        }
    }
}

/// The ground in figures: its extent, its boundary, and what it is made of.
struct PlanQuantities: View {
    let overlay: PlanOverlay

    /// How much of the boundary is wall, fence or not known.
    private var edges: [(String, Double)] { (overlay.boundary(nil)?.edgeClasses ?? [:]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    private func title(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    var body: some View {
        HouseSection("Ground", hanging: true) {
            HouseFact("Extent", String(format: "%.1f × %.1f m", overlay.widthM, overlay.heightM))
            if let b = overlay.outline(nil) {
                HouseFact("Boundary", String(format: "%.0f m²", b.area), note: ([Format.count(b.points.count, "side")] + edges.map { "\($0.0) " + String(format: "%.0f m", $0.1) }).joined(separator: ", "))
            }
            if let parts = overlay.landuse, !parts.isEmpty {
                ForEach(parts) { p in HouseFact(title(p.name), String(format: "%.1f m²", p.areaM2)) }
            } else if case .object(let areas)? = overlay.quantities?["areas"] {
                ForEach(areas.sorted { ($0.value.double ?? 0) > ($1.value.double ?? 0) }, id: \.key) { k, v in HouseFact(title(k), String(format: "%.1f m²", v.double ?? 0)) }
            }
            if edges.isEmpty, case .object(let lengths)? = overlay.quantities?["lengths"] {
                ForEach(lengths.sorted { $0.key < $1.key }, id: \.key) { k, v in HouseFact(title(k), String(format: "%.1f m", v.double ?? 0)) }
            }
            if case .object(let counts)? = overlay.quantities?["counts"] {
                let c = counts.sorted { $0.key < $1.key }.filter { !["area", "wall", "fence"].contains($0.key) }
                if !c.isEmpty { HouseFact("Things", c.map { Format.count($0.value.int ?? 0, $0.key, $0.key == "bush" ? "bushes" : $0.key.hasSuffix("s") ? $0.key : nil) }.joined(separator: ", ")) }
            }
        }
    }
}
