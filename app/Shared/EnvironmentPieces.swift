@preconcurrency import House
import SwiftUI

// What both apps show of an environment that came as a file, put together from the house's pieces.

extension EnvironmentManifest.Thing {
    /// A colour for the dot: the pipeline's own, else grey.
    var hex: String { color ?? "#8c8c88" }

    /// "tree, 4.7 m tall, 7.8 m²", with no lengths when the environment has no true scale.
    func line(metric: Bool) -> String {
        var p = [material.map { "\(cls), \($0)" } ?? cls]
        if metric, let h = height, h >= 0.05 { p.append(String(format: "%.1f m tall", h)) }
        if metric, let a = area, a >= 0.05 { p.append(String(format: "%.1f m²", a)) }
        return p.joined(separator: ", ")
    }

    /// Its footprint in the model's own axes, which have y up.
    var outline: SceneOutline? {
        let base = Float(z?.first ?? 0)
        let p = points.filter { $0.count >= 2 }.map { SIMD3<Float>(Float($0[0]), base, Float(-$0[1])) }
        guard p.count > 1 else { return nil }
        let top = z.flatMap { $0.count > 1 ? Float($0[1]) : nil }
        return SceneOutline(points: p, closed: shape != "line", top: top.flatMap { $0 - base > 0.1 ? $0 : nil }, hex: color ?? "#d97757")
    }
}

extension EnvironmentManifest {
    /// "14.0 × 10.0 m", the ground the plan covers.
    func ground(_ plan: PlanOverlay?) -> String? {
        guard metric, let plan else { return nil }
        return String(format: "%.1f × %.1f m", plan.widthM, plan.heightM)
    }
    var scaleLine: String { metric ? (scaleEstimated == true ? "Estimated, about ±10 %" : "Measured with a tape") : "None yet" }
    /// The things worth a line of their own first, then the small and the unsure ones.
    var thingsInOrder: [Thing] { let all = things ?? []; return all.filter { $0.minor != true } + all.filter { $0.minor == true } }
    static func day(_ stamp: String?) -> String? {
        guard let stamp else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(stamp.prefix(19))).map { House.When.day($0) }
    }
}

/// One thing on a list: a dot in its colour, its name, what it is. Chosen, it is outlined on the model.
struct ThingRow: View {
    let thing: EnvironmentManifest.Thing
    let metric: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: House.Space.sm + 2) {
                Circle().fill(Color(hex: thing.hex)).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                VStack(alignment: .leading, spacing: 2) {
                    Text(thing.name).font(House.Face.text(House.Face.body)).foregroundStyle(House.Ink.selected).lineLimit(1)
                    if selected, let d = thing.description, !d.isEmpty {
                        Text(d).font(House.Face.text(House.Face.caption + 1)).foregroundStyle(House.Ink.text)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: House.Space.sm)
                Text(thing.line(metric: metric)).font(House.Face.text(House.Face.caption + 1)).foregroundStyle(House.Ink.quiet).lineLimit(1)
            }
            .padding(.horizontal, House.Row.inset)
            .padding(.vertical, House.Space.xs + 1)
            .frame(minHeight: House.touch ? 44 : House.Page.fact)
            .background(HousePill(hot: hovered, selected: selected))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The picture of a thing in a grid of them: the image, its name, a quiet line. No box about it.
struct PictureTile: View {
    let picture: URL?
    let title: String
    var line: String? = nil
    var busy = false
    var symbol = "viewfinder"
    var height: CGFloat = 140
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: House.Space.sm) {
            Color.clear.frame(height: height).frame(maxWidth: .infinity)
                .overlay {
                    if let picture { FileImage(url: picture, maxPixel: 900).aspectRatio(contentMode: .fill) }
                    else { House.Ink.tagFill.overlay { HouseIcon(name: symbol, ink: House.Ink.quiet) } }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(hovered ? House.Ink.edge : House.Ink.hairline))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: House.Space.xs + 2) {
                    Text(title).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(House.Ink.selected).lineLimit(1)
                    if busy { ProgressView().controlSize(.mini) }
                }
                if let line { Text(line).font(House.Face.text(House.Face.caption + 1)).foregroundStyle(House.Ink.quiet).lineLimit(1) }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(House.Motion.hover, value: hovered)
    }
}

/// A frame for something with a ground of its own on a page: a model, a plan, a picture.
struct Framed: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: House.Radius.card, style: .continuous)
        content.background(House.Ink.tagFill).clipShape(shape).overlay(shape.strokeBorder(House.Ink.hairline))
    }
}
extension View { func framed() -> some View { modifier(Framed()) } }

/// What one received environment's page has read of its file.
@MainActor @Observable
final class ReceivedContents {
    private(set) var model: URL?
    private(set) var plan: PlanOverlay?
    private(set) var photo: URL?
    private(set) var sheet: URL?
    private(set) var problem: String?

    func load(_ e: ReceivedEnvironment, from library: ReceivedLibrary) async {
        do {
            plan = try await library.plan(of: e)
            photo = try await library.open("plan.jpg", of: e)
            model = try await library.open("model.usdz", of: e)
            sheet = try await library.open("plan.pdf", of: e)
            problem = nil
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }
}

/// The facts, things and measurements of a received environment: the same on both apps.
struct ReceivedDetails: View {
    let environment: ReceivedEnvironment
    let contents: ReceivedContents
    @Binding var selected: String?

    private var m: EnvironmentManifest { environment.manifest }

    var body: some View {
        VStack(alignment: .leading, spacing: House.Page.gap) {
            VStack(alignment: .leading, spacing: 0) {
                if let g = m.ground(contents.plan) { HouseFact("Ground", g) }
                HouseFact("Scale", m.scaleLine)
                if let d = EnvironmentManifest.day(m.asset.createdAt ?? m.createdAt) { HouseFact("Made", d) }
                HouseFact("Received", House.When.day(environment.received))
            }
            .padding(.horizontal, -House.Row.inset)
            let things = m.thingsInOrder
            if !things.isEmpty {
                HouseSection("Things", hanging: true) {
                    HouseStack(things, first: 12) { t in
                        ThingRow(thing: t, metric: m.metric, selected: selected == t.id) { selected = selected == t.id ? nil : t.id }
                    }
                }
            }
            if m.metric, let lengths = m.measurements, !lengths.isEmpty {
                HouseSection("Measured", hanging: true) {
                    ForEach(Array(lengths.enumerated()), id: \.offset) { i, l in HouseFact("Tape \(i + 1)", String(format: "%.2f m", l.meters)) }
                }
            }
        }
    }
}

/// The plan of a received environment, with the two ways to look at it.
struct ReceivedPlan: View {
    let plan: PlanOverlay
    let photo: URL?
    var layers: PlanLayers

    var body: some View {
        PlanDrawing(overlay: plan, picture: photo, layers: layers, rotation: plan.longestSideAngle(nil))
    }
}
