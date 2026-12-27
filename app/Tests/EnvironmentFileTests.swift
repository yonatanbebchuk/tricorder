import XCTest
import zlib

/// The reader against files made here by hand, byte for byte as `tricorder/share.py` lays them out: a zip whose entries are stored.
final class EnvironmentFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "tricorder-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func manifest(format: String = "tricorder.environment", version: Int = 1, id: String = "made-up-yard") -> Data {
        Data("""
        {"format":"\(format)","version":\(version),"id":"\(id)","name":"Made-up yard","created_at":"2026-01-02T03:04:05","exported_at":"2026-01-03T03:04:05",
         "asset":{"id":"siteplan-1","kind":"siteplan","name":"Plan"},"metric":true,"triangles":12,"unknown":{"later":1},
         "bounds":{"min":[0,0,0],"max":[4,3,2]},"files":["environment.json","model.usdz"],
         "things":[{"id":"a","name":"Shed","class":"object","shape":"polygon","points":[[0,0],[1,0],[1,1]],"height":2.0}]}
        """.utf8)
    }

    /// A zip of stored entries; `spoil` changes the stored bytes after the checksum was taken.
    private func write(_ entries: [(String, Data)], method: UInt16 = 0, spoil: String? = nil, as name: String = "yard.tricorder") throws -> URL {
        var out = Data(), dir = Data()
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        for (n, d) in entries {
            let crc = Int(d.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(d.count)) })
            var common = le16(Int(method))
            for v in [0, 33] { common += le16(v) }                                   // the time and the day
            for v in [crc, d.count, d.count] { common += le32(v) }
            common += le16(n.utf8.count)
            dir += le32(0x0201_4b50)
            for v in [20, 20, 0] { dir += le16(v) }
            dir += common
            for _ in 0..<4 { dir += le16(0) }
            for v in [0, out.count] { dir += le32(v) }
            dir += Data(n.utf8)
            out += le32(0x0403_4b50)
            for v in [20, 0] { out += le16(v) }
            out += common
            out += le16(0)
            out += Data(n.utf8)
            out += n == spoil ? Data(d.map { $0 ^ 1 }) : d
        }
        let start = out.count
        out += dir
        out += le32(0x0605_4b50)
        for v in [0, 0, entries.count, entries.count] { out += le16(v) }
        for v in [dir.count, start] { out += le32(v) }
        out += le16(0)
        let url = folder.appending(path: name)
        try out.write(to: url)
        return url
    }

    private func assertRefused(_ url: URL, _ expected: EnvironmentFileError, line: UInt = #line) {
        XCTAssertThrowsError(try EnvironmentFile(reading: url), line: line) { XCTAssertEqual($0 as? EnvironmentFileError, expected, line: line) }
    }

    func testReadsWhatIsInIt() throws {
        let model = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0) })
        let f = try EnvironmentFile(reading: write([("environment.json", manifest()), ("model.usdz", model)]))
        XCTAssertEqual(f.manifest.name, "Made-up yard")
        XCTAssertEqual(f.manifest.things?.first?.cls, "object")
        XCTAssertTrue(f.manifest.metric)
        XCTAssertFalse(f.has("plan.json"))
        let to = folder.appending(path: "out/model.usdz")
        try f.extract("model.usdz", to: to)
        XCTAssertEqual(try Data(contentsOf: to), model)
        try f.extract("model.usdz", to: to)      // over the one that is there
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: to.deletingLastPathComponent().path), ["model.usdz"])
    }

    func testRefusesWhatIsNotOne() throws {
        let junk = folder.appending(path: "a.tricorder")
        try Data("hello".utf8).write(to: junk)
        assertRefused(junk, .notOne)
        assertRefused(try write([("environment.json", manifest(format: "else")), ("model.usdz", Data([1]))]), .notOne)
        assertRefused(try write([("model.usdz", Data([1]))]), .notOne)
        assertRefused(try write([("environment.json", manifest())]), .missing("model"))
    }

    func testSaysThatANewerOneIsNewer() throws {
        assertRefused(try write([("environment.json", manifest(version: 2)), ("model.usdz", Data([1]))]), .newer(2))
    }

    func testRefusesOneCutShort() throws {
        let url = try write([("environment.json", manifest()), ("model.usdz", Data(count: 5000))])
        try Data(contentsOf: url).prefix(3000).write(to: url)
        assertRefused(url, .notOne)
    }

    func testABrokenModelLeavesNothingBehind() throws {
        let f = try EnvironmentFile(reading: write([("environment.json", manifest()), ("model.usdz", Data(count: 5000))], spoil: "model.usdz"))
        let to = folder.appending(path: "out/model.usdz")
        XCTAssertThrowsError(try f.extract("model.usdz", to: to)) { XCTAssertEqual($0 as? EnvironmentFileError, .broken("model.usdz")) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: to.deletingLastPathComponent().path), [])
    }

    func testNamesThatArePathsAreNotThere() throws {
        let f = try EnvironmentFile(reading: write([("environment.json", manifest()), ("model.usdz", Data([1])), ("../plan.json", Data([1])), ("a/plan.pdf", Data([1]))]))
        XCTAssertFalse(f.has("../plan.json"))
        XCTAssertFalse(f.has("a/plan.pdf"))
    }

    @MainActor func testTheLibraryKeepsReplacesAndForgets() async throws {
        let library = ReceivedLibrary(folder: folder.appending(path: "kept"), caches: folder.appending(path: "caches"))
        let sent = try write([("environment.json", manifest()), ("model.usdz", Data([1, 2, 3]))])
        let first = try await library.receive(sent)
        let model = try await library.open("model.usdz", of: first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(model)), Data([1, 2, 3]))
        let again = try await library.receive(write([("environment.json", manifest()), ("model.usdz", Data([4]))], as: "again.tricorder"))
        XCTAssertEqual(library.all.count, 1)
        let newer = try await library.open("model.usdz", of: again)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(newer)), Data([4]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sent.path))
        // an id made to climb out of the folder stays in it
        let sly = try await library.receive(write([("environment.json", manifest(id: "../../sly")), ("model.usdz", Data([1]))], as: "sly.tricorder"))
        XCTAssertEqual(sly.file.deletingLastPathComponent().lastPathComponent, "kept")
        try FileManager.default.removeItem(at: sly.file)      // not through delete: that would use the Mac's Trash
        await library.load()
        XCTAssertEqual(library.all.map(\.id), [again.id])
    }
}
