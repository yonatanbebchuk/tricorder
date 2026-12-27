import Foundation

// The site plan as data: `overlay.json` in the record, `plan.json` in an environment file. Metres, [x east, y north].

/// A named element on a site plan (overlay.json / elements.json), in plan metres.
struct PlanElement: Decodable, Sendable, Hashable, Identifiable {
    var id: String
    var cls: String
    var name: String
    var material: String?
    var shape: String
    var points: [[Double]]
    var z: [Double]?
    var lengthM: Double?
    var areaM2: Double?
    var heightM: Double?
    var source: String
    var entity: String?
    var confidence: Double?
    var color: String?
    var description: String?
    var note: String?
    var minor: Bool?                   // a small or unsure generated entity: listed, not drawn large

    enum CodingKeys: String, CodingKey {
        case id, cls, name, material, shape, points, z, source, entity, confidence, color, description, note, minor
        case lengthM = "length_m", areaM2 = "area_m2", heightM = "height_m"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        cls = try c.decodeIfPresent(String.self, forKey: .cls) ?? "object"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? cls
        material = try c.decodeIfPresent(String.self, forKey: .material)
        shape = try c.decodeIfPresent(String.self, forKey: .shape) ?? "polygon"
        points = try c.decodeIfPresent([[Double]].self, forKey: .points) ?? []
        z = try c.decodeIfPresent([Double].self, forKey: .z)
        lengthM = try c.decodeIfPresent(Double.self, forKey: .lengthM)
        areaM2 = try c.decodeIfPresent(Double.self, forKey: .areaM2)
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "inventory"
        entity = try c.decodeIfPresent(String.self, forKey: .entity)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        minor = try c.decodeIfPresent(Bool.self, forKey: .minor)
    }
}

/// overlay.json on a site plan: what the app draws over the orthomosaic, all in metres.
struct PlanOverlay: Decodable, Sendable, Hashable {
    struct Contour: Decodable, Sendable, Hashable { var level: Double; var index: Bool; var points: [[Double]] }
    struct Measurement: Decodable, Sendable, Hashable { var id: String; var source: String; var meters: Double; var a: [Double]; var b: [Double] }
    struct Polygon: Decodable, Sendable, Hashable { var points: [[Double]]; var lengths: [Double]; var area: Double }
    struct Edge: Decodable, Sendable, Hashable { var a: [Double]; var b: [Double]; var cls: String; var length: Double }
    struct Opening: Decodable, Sendable, Hashable, Identifiable {
        var cls: String; var name: String; var edge: Int; var a: [Double]; var b: [Double]; var width: Double; var swing: Int
        var id: String { "\(cls)-\(edge)-\(a)" }
    }
    /// A traced boundary with its edges classified (wall / fence / unknown) and the openings snapped onto it.
    struct Boundary: Decodable, Sendable, Hashable {
        var points: [[Double]]; var lengths: [Double]; var area: Double; var edges: [Edge]; var openings: [Opening]
        var edgeClasses: [String: Double]
        enum CodingKeys: String, CodingKey { case points, lengths, area, edges, openings, edgeClasses = "edge_classes" }
    }
    struct PolyPart: Decodable, Sendable, Hashable { var exterior: [[Double]]; var holes: [[[Double]]] }
    struct LandUse: Decodable, Sendable, Hashable, Identifiable {
        var material: String; var name: String; var source: String; var element: String?; var color: String?; var areaM2: Double; var polygons: [PolyPart]
        var id: String { "\(material)-\(element ?? name)" }
        enum CodingKeys: String, CodingKey { case material, name, source, element, color, polygons, areaM2 = "area_m2" }
    }
    var pxPerM: Double
    var xMin: Double
    var yMax: Double
    var widthPx: Int
    var heightPx: Int
    var widthM: Double
    var heightM: Double
    var contourInterval: Double?
    var sheetScale: Int?
    var contours: [Contour]
    var footprint: [[[Double]]]
    var measurements: [Measurement]
    var walls: [[[Double]]]?
    var edges: [[[Double]]]?
    var polygons: [Polygon]?
    var axisDeg: Double?
    var alignDeg: Double?
    var elements: [PlanElement]?
    var quantities: [String: JSONValue]?
    var boundarySource: String?
    var boundaries: [String: Boundary]?
    var landuse: [LandUse]?
    var wallsAll: [[[Double]]]?

    /// The boundary the drawing is built on (walls first, else the footprint).
    func boundary(_ source: String?) -> Boundary? {
        guard let b = boundaries, !b.isEmpty else { return nil }
        return b[source ?? boundarySource ?? "walls"] ?? b[boundarySource ?? "walls"] ?? b.values.first
    }

    enum CodingKeys: String, CodingKey {
        case contours, footprint, measurements, walls, edges, polygons, elements, quantities, boundaries, landuse
        case axisDeg = "axis_deg", alignDeg = "align_deg", boundarySource = "boundary_source", wallsAll = "walls_all"
        case pxPerM = "px_per_m", xMin = "x_min", yMax = "y_max", widthPx = "width_px", heightPx = "height_px"
        case widthM = "width_m", heightM = "height_m", contourInterval = "contour_interval", sheetScale = "sheet_scale"
    }
}
