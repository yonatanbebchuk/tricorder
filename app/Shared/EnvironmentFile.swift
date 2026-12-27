import Foundation
import zlib

// The environment file, `<name>.tricorder`: one environment as one file (docs/ENVIRONMENT_FILE.md). `tricorder/share.py`
// is its only writer; this is the apps' reader. Foundation alone, so both apps and the tests take it as it is.

enum EnvironmentFileError: LocalizedError, Equatable {
    case notOne, newer(Int), broken(String), missing(String)

    var errorDescription: String? {
        switch self {
        case .notOne: "This is not an environment made by Tricorder."
        case .newer(let v): "This environment was made by a newer Tricorder (format \(v)). Update this app to open it."
        case .broken(let what): "The file is damaged (\(what)). Ask for it to be sent again."
        case .missing(let name): "The file has no \(name) in it."
        }
    }
}

/// What the file says about itself, `environment.json`. A key it does not know is ignored; a version it does not know is refused.
struct EnvironmentManifest: Decodable, Sendable, Hashable {
    static let format = "tricorder.environment", version = 1

    struct AssetInfo: Decodable, Sendable, Hashable {
        var id: String, kind: String, name: String
        var createdAt: String?
        enum CodingKeys: String, CodingKey { case id, kind, name, createdAt = "created_at" }
    }
    struct Bounds: Decodable, Sendable, Hashable { var min: [Double]; var max: [Double] }
    struct Thing: Decodable, Sendable, Hashable, Identifiable {
        var id: String, name: String, cls: String
        var shape: String?
        var points: [[Double]]
        var z: [Double]?
        var height: Double?, area: Double?
        var material: String?, color: String?, description: String?
        var minor: Bool?
        enum CodingKeys: String, CodingKey { case id, name, shape, points, z, height, area, material, color, description, minor, cls = "class" }
    }
    struct Measurement: Decodable, Sendable, Hashable { var a: [Double]; var b: [Double]; var meters: Double }

    var format: String, version: Int
    var id: String, name: String
    var createdAt: String?, exportedAt: String?
    var asset: AssetInfo
    var metric: Bool
    var scaleEstimated: Bool?
    var bounds: Bounds?
    var triangles: Int?
    var things: [Thing]?
    var measurements: [Measurement]?
    var files: [String]

    enum CodingKeys: String, CodingKey {
        case format, version, id, name, asset, metric, bounds, triangles, things, measurements, files
        case createdAt = "created_at", exportedAt = "exported_at", scaleEstimated = "scale_estimated"
    }

    /// Read from the bytes of `environment.json`. The format and the version are looked at before anything else, so a
    /// newer file says that it is newer and not that some key of it could not be read.
    static func read(_ data: Data) throws -> EnvironmentManifest {
        struct Head: Decodable { var format: String?; var version: Int? }
        guard let head = try? JSONDecoder().decode(Head.self, from: data), head.format == format, let v = head.version else { throw EnvironmentFileError.notOne }
        guard v <= version else { throw EnvironmentFileError.newer(v) }
        do { return try JSONDecoder().decode(EnvironmentManifest.self, from: data) } catch { throw EnvironmentFileError.broken("its description") }
    }
}

/// An environment file on disk: its manifest, and its entries by name. The entries of the zip are stored and never
/// compressed, so reading one is copying a stretch of the file.
struct EnvironmentFile: Sendable {
    static let pathExtension = "tricorder"

    private struct Entry: Sendable { var offset: UInt64; var size: Int; var crc: UInt32 }

    let url: URL
    let manifest: EnvironmentManifest
    private let entries: [String: Entry]

    init(reading url: URL) throws {
        self.url = url
        guard let h = try? FileHandle(forReadingFrom: url) else { throw EnvironmentFileError.notOne }
        defer { try? h.close() }
        entries = try Self.directory(h)
        guard let e = entries["environment.json"] else { throw EnvironmentFileError.notOne }
        manifest = try EnvironmentManifest.read(Self.bytes(h, e, "environment.json"))
        guard entries["model.usdz"] != nil else { throw EnvironmentFileError.missing("model") }
    }

    func has(_ name: String) -> Bool { entries[name] != nil }

    /// A small entry, whole.
    func data(_ name: String) throws -> Data {
        guard let e = entries[name] else { throw EnvironmentFileError.missing(name) }
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        return try Self.bytes(h, e, name)
    }

    /// Copy an entry out to a file, a stretch at a time. It appears under its name only once it is whole and its
    /// checksum is right, so a file that is there is a good one.
    func extract(_ name: String, to destination: URL) throws {
        guard let e = entries[name] else { throw EnvironmentFileError.missing(name) }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = destination.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: part) }
        guard fm.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let from = try FileHandle(forReadingFrom: url), to = try FileHandle(forWritingTo: part)
        defer { try? from.close() }
        do {
            defer { try? to.close() }
            try from.seek(toOffset: e.offset)
            var left = e.size, crc: uLong = 0
            while left > 0 {
                let n = try autoreleasepool { () -> Int in
                    guard let chunk = try from.read(upToCount: min(left, 4 << 20)), !chunk.isEmpty else { throw EnvironmentFileError.broken(name) }
                    crc = Self.crc(crc, chunk)
                    try to.write(contentsOf: chunk)
                    return chunk.count
                }
                left -= n
            }
            guard UInt32(truncatingIfNeeded: crc) == e.crc else { throw EnvironmentFileError.broken(name) }
        }
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: part) } else { try fm.moveItem(at: part, to: destination) }
    }

    // MARK: the zip

    private static func crc(_ crc: uLong, _ data: Data) -> uLong {
        data.withUnsafeBytes { b in crc32(crc, b.bindMemory(to: Bytef.self).baseAddress, uInt(b.count)) }
    }

    private static func bytes(_ h: FileHandle, _ e: Entry, _ name: String) throws -> Data {
        guard e.size > 0 else { return Data() }
        try h.seek(toOffset: e.offset)
        guard let d = try h.read(upToCount: e.size), d.count == e.size, UInt32(truncatingIfNeeded: crc(0, d)) == e.crc else { throw EnvironmentFileError.broken(name) }
        return d
    }

    /// The zip's directory, from the end of the file. Names that are paths, and entries that are compressed, are not ours.
    private static func directory(_ h: FileHandle) throws -> [String: Entry] {
        let size = try h.seekToEnd()
        guard size >= 22 else { throw EnvironmentFileError.notOne }
        let tailSize = min(size, 22 + 65_535)
        try h.seek(toOffset: size - tailSize)
        let tail = [UInt8](try h.readToEnd() ?? Data())
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { u32(tail, $0) == 0x0605_4b50 }) else { throw EnvironmentFileError.notOne }
        let count = Int(u16(tail, end + 10)), length = Int(u32(tail, end + 12)), start = UInt64(u32(tail, end + 16))
        guard start + UInt64(length) <= size else { throw EnvironmentFileError.broken("its list of files") }
        try h.seek(toOffset: start)
        let dir = [UInt8](length > 0 ? try h.read(upToCount: length) ?? Data() : Data())
        guard dir.count == length else { throw EnvironmentFileError.broken("its list of files") }
        var out: [String: Entry] = [:], p = 0
        for _ in 0..<count {
            guard p + 46 <= dir.count, u32(dir, p) == 0x0201_4b50 else { throw EnvironmentFileError.broken("its list of files") }
            let method = u16(dir, p + 10), crc = u32(dir, p + 16), packed = Int(u32(dir, p + 20)), whole = Int(u32(dir, p + 24))
            let nameLength = Int(u16(dir, p + 28)), extra = Int(u16(dir, p + 30)), comment = Int(u16(dir, p + 32)), local = UInt64(u32(dir, p + 42))
            guard p + 46 + nameLength <= dir.count else { throw EnvironmentFileError.broken("its list of files") }
            let name = String(decoding: dir[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            p += 46 + nameLength + extra + comment
            guard method == 0, packed == whole, !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { continue }
            try h.seek(toOffset: local)
            guard let head = try h.read(upToCount: 30).map({ [UInt8]($0) }), head.count == 30, u32(head, 0) == 0x0403_4b50 else { throw EnvironmentFileError.broken(name) }
            let offset = local + 30 + UInt64(u16(head, 26)) + UInt64(u16(head, 28))
            guard offset + UInt64(whole) <= size else { throw EnvironmentFileError.broken(name) }
            out[name] = Entry(offset: offset, size: whole, crc: crc)
        }
        return out
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(u16(b, i)) | UInt32(u16(b, i + 2)) << 16 }
}
