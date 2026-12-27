@preconcurrency import House
import SwiftUI

/// Add tape measurements: browse the frames of a video recording, click two points on one, type the metres.
/// Items are pixels on original frames; the layout run turns them into 3D constraints on whichever model it uses.
struct MeasurementsEditor: View {
    let env: EnvironmentRecord
    @Binding var items: [MeasurementItem]
    @Binding var north: MeasurementNorth?

    @State private var sourceId: String?
    @State private var frames: [String] = []
    @State private var selectedFrame: String?
    @State private var pointA: CGPoint?
    @State private var pointB: CGPoint?
    @State private var imageSize: CGSize = .zero
    @State private var meters = ""
    @State private var note = ""
    @State private var bearingText = ""

    private var videos: [RecordingRecord] { env.videoRecordings }
    private var source: RecordingRecord? { sourceId.flatMap { id in videos.first { $0.rec.id == id } } }
    private var frameURL: URL? { selectedFrame.flatMap { source?.imagesDir.appending(path: $0) } }

    private var typed: Double? { Double(meters.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: House.Page.gap) {
            if !items.isEmpty || north != nil { measured }
            if videos.isEmpty {
                HouseEmpty("Lengths are marked on the frames of a video, and there is none here yet.")
            } else {
                HouseSection("Mark a length", why: "Choose a frame, click its two ends, and type what the tape said. North is the compass bearing you read standing where the frame was shot, facing the same way.") {
                    if videos.count > 1 { HouseChoice(title: source?.rec.name ?? "Video") { ForEach(videos) { v in Button(v.rec.name) { sourceId = v.rec.id } } } }
                } content: { marking }
            }
        }
        .onAppear { if sourceId == nil { sourceId = videos.first?.rec.id } }
        .task(id: sourceId) {
            frames = []
            guard let dir = source?.imagesDir else { return }
            frames = await Task.detached { ManifestStore.frames(of: dir.deletingLastPathComponent()) }.value
            if selectedFrame == nil || !frames.contains(selectedFrame!) { selectedFrame = frames.count > 2 ? frames[frames.count / 3] : frames.first }
        }
        .onChange(of: selectedFrame) { _, _ in pointA = nil; pointB = nil }
    }

    private var measured: some View {
        HouseSection("Lengths", hanging: true) {
            ForEach(items) { item in
                HStack(spacing: House.Space.md) {
                    if item.isMesh { HouseIcon(name: "cube.transparent").frame(width: 36) } else { ItemPreview(item: item, dir: env.recording(item.recording)?.imagesDir, height: 48).frame(width: 36) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.2f m", item.meters)).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(House.Ink.selected)
                        Text([item.note, item.isMesh ? "on \(env.asset(item.model ?? "")?.asset.name ?? "a model")" : "\(env.recording(item.recording)?.rec.name ?? item.recording), \(item.frame)"].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                            .font(.quietLine).foregroundStyle(House.Ink.quiet).lineLimit(1)
                    }
                    Spacer(minLength: House.Space.sm)
                    if !item.isMesh, item.a.count >= 2, item.b.count >= 2 { HouseTextLink("Show") { show(item) } }
                    RemoveButton { items.removeAll { $0.id == item.id } }
                }
                .padding(.horizontal, House.Row.inset).padding(.vertical, House.Space.xs)
            }
            if let n = north {
                HStack(spacing: 0) {
                    HouseFact("North", "\(Format.number(n.bearing, digits: 1))°", note: "at \(n.frame)")
                    RemoveButton(help: "Forget north") { north = nil }.padding(.trailing, House.Row.inset)
                }
            }
        }
    }

    @ViewBuilder private var marking: some View {
        VStack(alignment: .leading, spacing: House.Space.sm) {
            if frames.isEmpty {
                Text("Its frames have not been taken yet.").font(.line).foregroundStyle(House.Ink.quiet)
            } else {
                FrameStrip(frames: frames, dir: source?.imagesDir, selected: $selectedFrame)
            }
            if let url = frameURL {
                PointPicker(url: url, a: $pointA, b: $pointB, imageSize: $imageSize).frame(height: 440)
                HStack(spacing: House.Space.sm) {
                    if pointB == nil {
                        Text(pointA == nil ? "Click the first end" : "Now the other end").font(.line).foregroundStyle(House.Ink.text)
                    } else {
                        HouseField(prompt: "Metres", text: $meters, width: 90, autofocus: true, submit: add)
                        HouseField(prompt: "What it is", text: $note, width: 220, submit: add)
                        HouseWordButton("Add", strong: true) { add() }.disabled(typed == nil)
                    }
                    if pointA != nil { HouseTextLink("Clear") { pointA = nil; pointB = nil } }
                    Spacer(minLength: House.Space.sm)
                    HouseField(prompt: "Bearing °", text: $bearingText, width: 90, submit: setNorth)
                    HouseWordButton("Set north") { setNorth() }.disabled(Double(bearingText) == nil)
                }
            }
        }
    }

    /// Back to the frame a length was marked on, with its ends. The frame changing clears the ends, so they are put
    /// down after it has.
    private func show(_ item: MeasurementItem) {
        sourceId = item.recording
        selectedFrame = item.frame
        Task {
            pointA = CGPoint(x: item.a[0], y: item.a[1])
            pointB = CGPoint(x: item.b[0], y: item.b[1])
        }
    }

    private func add() {
        guard let a = pointA, let b = pointB, let f = selectedFrame, let src = sourceId, let m = typed else { return }
        let n = (items.map { Int($0.id.dropFirst()) ?? 0 }.max() ?? 0) + 1
        items.append(MeasurementItem(id: "m\(n)", recording: src, frame: f, a: [a.x.rounded(), a.y.rounded()], b: [b.x.rounded(), b.y.rounded()],
                                     meters: m, note: note.isEmpty ? nil : note, imageSize: [Int(imageSize.width), Int(imageSize.height)], at: Format.now()))
        pointA = nil; pointB = nil; meters = ""; note = ""
    }

    private func setNorth() {
        guard let f = selectedFrame, let src = sourceId, let b = Double(bearingText) else { return }
        north = MeasurementNorth(recording: src, frame: f, bearing: b)
    }
}

/// Horizontal strip of frame thumbnails with a slider to scrub through the walk.
struct FrameStrip: View {
    let frames: [String]
    let dir: URL?
    @Binding var selected: String?
    @State private var index: Double = 0

    var body: some View {
        VStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) {
                        ForEach(frames, id: \.self) { f in
                            FileImage(url: dir?.appending(path: f), maxPixel: 200)
                                .frame(width: 66, height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(f == selected ? House.Ink.selected : .clear, lineWidth: 2))
                                .onTapGesture { selected = f }
                                .id(f)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 118)
                .onChange(of: selected) { _, f in
                    if let f, let i = frames.firstIndex(of: f) { index = Double(i); withAnimation { proxy.scrollTo(f, anchor: .center) } }
                }
            }
            if frames.count > 1 {
                HStack {
                    Slider(value: $index, in: 0...Double(frames.count - 1), step: 1) { _ in selected = frames[Int(index)] }
                    Text(selected ?? "").font(.figures).foregroundStyle(House.Ink.quiet).frame(width: 110, alignment: .trailing)
                }
            }
        }
    }
}

/// The frame at full size; two clicks place its ends A and B, stored in original pixels.
struct PointPicker: View {
    let url: URL
    @Binding var a: CGPoint?
    @Binding var b: CGPoint?
    @Binding var imageSize: CGSize

    var body: some View {
        GeometryReader { geo in
            let rect = fitRect(in: geo.size)
            let size = imageSize, pa = a, pb = b
            ZStack(alignment: .topLeading) {
                FileImage(url: url, maxPixel: 2400)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                Canvas { ctx, _ in
                    guard size != .zero else { return }
                    func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x / size.width * rect.width, y: rect.minY + p.y / size.height * rect.height) }
                    if let pa, let pb {
                        var path = Path(); path.move(to: pt(pa)); path.addLine(to: pt(pb))
                        ctx.stroke(path, with: .color(PlanInk.measured), lineWidth: 2)
                    }
                    for (p, color, label) in [(pa, PlanInk.measured, "A"), (pb, PlanInk.measured, "B")] {
                        guard let p else { continue }
                        let c = pt(p)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(color), lineWidth: 2)
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(color))
                        ctx.draw(Text(label).font(.system(size: 12, weight: .bold)).foregroundStyle(color), at: CGPoint(x: c.x + 12, y: c.y - 10))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 1, coordinateSpace: .local) { loc in
                guard imageSize != .zero, rect.contains(loc) else { return }
                let px = CGPoint(x: (loc.x - rect.minX) / rect.width * imageSize.width, y: (loc.y - rect.minY) / rect.height * imageSize.height)
                if a == nil { a = px } else if b == nil { b = px } else { a = px; b = nil }
            }
        }
        .framed()
        .task(id: url) { imageSize = await Task.detached { ImageInfo.pixelSize(url) }.value ?? .zero }
    }

    private func fitRect(in size: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: size) }
        let aspect = imageSize.width / imageSize.height
        var w = size.width, h = w / aspect
        if h > size.height { h = size.height; w = h * aspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

/// A measurement item as its frame thumbnail with the line drawn on it.
struct ItemPreview: View {
    let item: MeasurementItem
    let dir: URL?
    var height: CGFloat = 96

    var body: some View {
        let w = CGFloat(item.imageSize?.first ?? 2160), h = CGFloat(item.imageSize?.last ?? 3840)
        let width = height * w / h
        ZStack(alignment: .topLeading) {
            FileImage(url: dir?.appending(path: item.frame), maxPixel: 300).frame(width: width, height: height)
            Canvas { ctx, _ in
                guard item.a.count >= 2, item.b.count >= 2 else { return }
                let a = CGPoint(x: item.a[0] / w * width, y: item.a[1] / h * height), b = CGPoint(x: item.b[0] / w * width, y: item.b[1] / h * height)
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(PlanInk.measured), lineWidth: 2)
                ctx.fill(Path(ellipseIn: CGRect(x: a.x - 3, y: a.y - 3, width: 6, height: 6)), with: .color(PlanInk.measured))
                ctx.fill(Path(ellipseIn: CGRect(x: b.x - 3, y: b.y - 3, width: 6, height: 6)), with: .color(PlanInk.measured))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}
