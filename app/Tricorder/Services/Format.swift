import Foundation
@preconcurrency import House

enum Format {
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    /// The pipeline's timestamp format (local time, no zone).
    static func now() -> String { stamp.string(from: Date()) }
    static func parse(_ t: String?) -> Date? { t.flatMap { stamp.date(from: $0) } }

    static func size(_ b: Int) -> String {
        let d = Double(b)
        if d > 1e9 { return String(format: "%.2f GB", d / 1e9) }
        if d > 1e6 { return String(format: "%.1f MB", d / 1e6) }
        if d > 1e3 { return String(format: "%.0f KB", d / 1e3) }
        return "\(b) B"
    }

    static func duration(_ s: Double?) -> String {
        guard let s else { return "" }
        if s < 90 { return "\(Int(s.rounded())) s" }
        if s < 5400 { return "\(Int((s / 60).rounded())) min" }
        return String(format: "%.1f h", s / 3600)
    }

    /// A moment of the record as the house says one: the time today, the day before that.
    static func when(_ t: String?) -> String {
        guard let d = parse(t) else { return "" }
        return Calendar.current.isDateInToday(d) ? "Today, " + House.When.time(d) : House.When.day(d)
    }

    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    /// "11:36"
    static func clock(_ t: String?) -> String {
        guard let t, t.count >= 16 else { return "" }
        let start = t.index(t.startIndex, offsetBy: 11)
        return String(t[start..<t.index(start, offsetBy: 5)])
    }

    static func number(_ v: Double, digits: Int = 2) -> String {
        var s = String(format: "%.\(digits)f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    static func stageMetrics(_ name: String, _ m: [String: JSONValue]) -> String {
        var p: [String] = []
        switch name {
        case "frames":
            if let n = m.int("images") { p.append("\(n) frames") }
            if let s = m.double("sharpness_median") { p.append("sharpness \(Int(s.rounded()))") }
        case "sfm":
            if let r = m.int("registered") { p.append("\(r)" + (m.int("images").map { " / \($0)" } ?? "") + " registered") }
            if let s = m.int("submodels"), s > 0 { p.append("\(s) model\(s > 1 ? "s" : "")") }
            if let e = m.double("reproj_px") { p.append(String(format: "%.2f px", e)) }
        case "register":
            if let r = m.int("new_registered") { p.append("\(r)" + (m.int("new_images").map { " / \($0)" } ?? "") + " new registered") }
            if let r = m.int("registered") { p.append("\(r) total") }
            if let e = m.double("reproj_px") { p.append(String(format: "%.2f px", e)) }
        case "dense":
            if let d = m.double("dense_points"), d > 0 { p.append(String(format: "%.1fM pts", d / 1e6)) }
            if let f = m.double("faces"), f > 0 { p.append(String(format: "%.1fM faces", f / 1e6)) }
        case "landmarks":
            if let n = m.int("prompts") { p.append("\(n) prompts") }
            if let s = m.int("structural"), s > 0 { p.append("\(s) structural") }
        case "solve":
            if let s = m.double("scale") { p.append(String(format: "scale %.4f", s)) }
            if let n = m.int("measurements") { p.append("\(n) meas.") }
            if let r = m.double("max_residual_cm") { p.append(String(format: "±%.1f cm", r)) }
        case "ortho":
            if let w = m.double("width_m"), let h = m.double("height_m") { p.append(String(format: "%.0f × %.0f m", w, h)) }
            if let px = m.double("px_per_m") { p.append(String(format: "%.0f px/m", px)) }
        case "trace":
            if let w = m.int("walls") { p.append("\(w) walls") }
            if let n = m.int("boundary_sides"), n > 0 { p.append("boundary \(n) sides") }
            if let a = m.double("boundary_area_m2") { p.append(String(format: "%.0f m²", a)) }
        case "draw":
            if let c = m.int("contours") { p.append("\(c) contours") }
            if let e = m.int("elements"), e > 0 { p.append("\(e) elements") }
            if let s = m.int("sheet_scale") { p.append("1:\(s)") }
        case "annotate":
            if let e = m.int("elements") { p.append("\(e) elements") }
            if let k = m.int("from_marks"), k > 0 { p.append("\(k) from marks") }
            if let l = m.int("landuse"), l > 0 { p.append("\(l) land uses") }
            if let o = m.int("openings"), o > 0 { p.append("\(o) openings") }
            if let b = m.string("boundary") { p.append("boundary: \(b)") }
        case "segment":
            if let f = m.int("frames") { p.append("\(f) frames") }
            if let n = m.int("masks") { p.append("\(n) masks") }
            if let c = m.string("carried_from") { p.append("carried from \(c)") }
        case "name":
            if let n = m.int("named") { p.append("\(n) named") }
            if let v = m.string("vlm") { p.append(v) }
            if let s = m.double("seconds_per_frame") { p.append(String(format: "%.0f s/frame", s)) }
        case "lift":
            if let n = m.int("labelled_faces"), let f = m.int("faces"), f > 0 { p.append(String(format: "%.1f%% of faces labelled", 100 * Double(n) / Double(f))) }
            if let l = m.int("labels") { p.append("\(l) labels") }
        case "entities":
            if let n = m.int("entities") { p.append("\(n) entities") }
            if case .object(let o)? = m["classes"] { p.append(o.map { "\($0.value.int ?? 0) \($0.key)" }.sorted().joined(separator: ", ")) }
        case "review":
            if m.bool("skipped") == true { p.append("skipped") }
            if let n = m.int("reviewed") { p.append("\(n) reviewed") }
            if let r = m.int("renamed"), r > 0 { p.append("\(r) renamed") }
            if let d = m.int("doubted"), d > 0 { p.append("\(d) doubted") }
        case "select":
            if let r = m.int("removes") { p.append("\(r) remove\(r == 1 ? "" : "s")") }
            if let k = m.int("patches"), k > 0 { p.append("\(k) patch\(k == 1 ? "" : "es")") }
            if let f = m.int("faces") { p.append("\(f) faces") }
        case "cut":
            if let f = m.int("faces_removed") { p.append("\(f) faces removed") }
            if let n = m.double("points_removed"), n > 0 { p.append(String(format: "%.1fM points removed", n / 1e6)) }
        case "complete":
            if let f = m.int("faces_added") { p.append("\(f) faces added") }
            if let n = m.int("points_added"), n > 0 { p.append("\(n) points added") }
        case "preview":
            if let f = m.double("faces"), f > 0 { p.append(String(format: "%.0fk faces", f / 1e3)) }
            if let s = m.int("size"), s > 0 { p.append(size(s)) }
        default: break
        }
        return p.joined(separator: ", ")
    }

    static func settingsLine(_ run: Run) -> String { settingsLine(kind: run.kind, run.settings) }

    static func settingsLine(kind: RunKind, _ s: RunSettings) -> String {
        switch kind {
        case .scan: return "\(s.features)+\(s.matcher == "LIGHTGLUE" ? "LightGlue" : "BF"), \(s.matching), dense L\(s.resLevel), \(s.measures) meas."
        case .extend: return "\(s.features)+\(s.matcher == "LIGHTGLUE" ? "LightGlue" : "BF"), dense L\(s.resLevel), \(s.measures) meas."
        case .identify: return "\(s.vlm), every \(s.every)th frame, up to \(s.framesCap), \(s.review == 1 ? "review" : "no review")"
        case .layout: return "\(s.pxPerM) px/m, contours \(number(s.contourM)) m, 1:\(s.sheetScale), boundary: \(s.boundary)"
        case .edit: return "voxel cut, ground fill, \(s.previewFaces / 1000)k preview"
        }
    }

    /// An asset's numbers as facts: (value, label). A label is a word or two, so it stands in the facts' own column.
    static func assetTiles(_ a: Asset) -> [(String, String)] {
        let m = a.metrics
        var t: [(String, String)] = []
        switch a.kind {
        case .model3d:
            if let r = m.int("registered") { t.append(("\(r)" + (m.int("images").map { " / \($0)" } ?? ""), "Frames")) }
            if let n = m.int("new_registered"), n > 0 { t.append(("\(n)", "New frames")) }
            if let d = m.double("dense_points"), d > 0 { t.append((String(format: "%.1fM", d / 1e6), "Points")) }
            if let f = m.double("faces"), f > 0 { t.append((String(format: "%.1fM", f / 1e6), "Faces")) }
            if let p = m.int("prompts") { t.append(("\(p)", "To measure")) }
        case .sitePlan:
            if let n = m.int("measurements") { t.append(("\(n)", "Taped")) }
            if let r = m.double("max_residual_cm") { t.append((String(format: "±%.1f cm", r), "Worst miss")) }
            if let e = m.int("elements"), e > 0 { t.append(("\(e)", "Elements")) }
            if let c = m.int("contours") { t.append(("\(c)", "Contours")) }
            if let s = m.int("sheet_scale") { t.append(("1:\(s)", "Sheet")) }
        }
        return t
    }

    /// A generated inventory's numbers as facts.
    static func inventoryTiles(_ r: Recording) -> [(String, String)] {
        let m = r.source.metrics ?? [:]
        var t: [(String, String)] = [("\(r.marks.count)", "Things")]
        if let f = m.int("frames") { t.append(("\(f)", "Frames")) }
        if let k = m.int("masks") { t.append(("\(k)", "Regions")) }
        if let v = m.string("vlm") { t.append((v, "Named by")) }
        if let n = m.int("reviewed"), n > 0 { t.append(("\(n)", "Reviewed")) }
        return t
    }

    static func videoLine(_ v: VideoInfo) -> String {
        var p: [String] = []
        if let c = v.count { p.append("\(c) photos") }
        if let d = v.durationS, d > 0 { p.append(duration(d)) }
        if let w = v.width, let h = v.height { p.append("\(w)×\(h)") }
        if let f = v.fps, f > 0 { p.append("\(Int(f.rounded())) fps") }
        if v.isHDR { p.append((v.hdr ?? "").uppercased() + " HDR") }
        return p.joined(separator: ", ")
    }

    static func warnings(recording: Recording?, run: Run) -> [String] {
        var w: [String] = []
        let f = recording?.frames.metrics ?? [:], s = run.stage(run.kind == .extend ? "register" : "sfm").metrics
        if let images = f.int("images"), let reg = s.int("registered"), images > 0, Double(reg) < 0.6 * Double(images) {
            let sub = s.int("submodels") ?? 0
            w.append("Only \(reg) of \(images) frames registered" + (sub > 1 ? " and COLMAP split the walk into \(sub) pieces" : "")
                     + ". Blank surfaces, blur or fast turns; try the ALIKED + LightGlue run.")
        }
        if let sh = f.double("sharpness_median"), sh < 80 {
            w.append("Frames are soft (sharpness median \(Int(sh.rounded())); above 150 is comfortable).")
        }
        for k in run.kind.stages {
            let st = run.stage(k)
            if let e = st.error, st.status == .failed {
                w.append(k == "preview" ? "3D preview export failed: \(e). The asset was still published; run again to retry."
                                        : "\(ManifestStore.stageLabels[k] ?? k) failed: \(e). Open its log.")
            }
        }
        if run.status == .cancelled { w.append("Run was cancelled.") }
        if run.status == .interrupted { w.append("The pipeline process died (Mac slept or was restarted?). Run again; finished stages are kept.") }
        return w
    }
}
