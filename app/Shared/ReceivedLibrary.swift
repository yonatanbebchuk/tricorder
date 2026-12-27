import Foundation
import Observation

/// An environment someone sent, as this device keeps it.
struct ReceivedEnvironment: Identifiable, Hashable, Sendable {
    let id: String
    let file: URL
    let manifest: EnvironmentManifest
    let received: Date
    let size: Int
}

/// The environments received as files. Each is kept as the one file it came as, so it can be sent on unchanged; what a
/// page shows of it is copied out into the caches the first time it is asked for, and again if the system cleared them.
@MainActor @Observable
final class ReceivedLibrary {
    private(set) var all: [ReceivedEnvironment] = []
    private(set) var loaded = false

    private let folder: URL
    private let caches: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Tricorder/received"),
         caches: URL = URL.cachesDirectory.appending(path: "Tricorder/received")) {
        self.folder = folder
        self.caches = caches
    }

    subscript(id: String) -> ReceivedEnvironment? { all.first { $0.id == id } }

    func load() async {
        let folder = folder
        all = await Task.detached(priority: .userInitiated) { Self.list(folder) }.value
        loaded = true
    }

    /// Take a file in. It is read first, so one that is not an environment changes nothing. The same environment sent
    /// again takes the place of what was here.
    @discardableResult
    func receive(_ url: URL) async throws -> ReceivedEnvironment {
        let folder = folder, caches = caches
        let id = try await Task.detached(priority: .userInitiated) { () -> String in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let part = folder.appending(path: ".\(UUID().uuidString).part")
            defer { try? fm.removeItem(at: part) }
            try fm.copyItem(at: url, to: part)
            let id = Self.key(try EnvironmentFile(reading: part).manifest)
            let kept = folder.appending(path: "\(id).\(EnvironmentFile.pathExtension)")
            if fm.fileExists(atPath: kept.path) { _ = try fm.replaceItemAt(kept, withItemAt: part) } else { try fm.moveItem(at: part, to: kept) }
            try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: kept.path)
            try? fm.removeItem(at: caches.appending(path: id))
            if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? fm.removeItem(at: url) }   // the copy the phone made to hand it over
            return id
        }.value
        await load()
        guard let r = self[id] else { throw EnvironmentFileError.broken("it could not be read back") }
        return r
    }

    /// One of the files inside, copied out if it is not there yet; nil when the environment has none by that name.
    func open(_ name: String, of e: ReceivedEnvironment) async throws -> URL? {
        let to = caches.appending(path: "\(e.id)/\(name)"), from = e.file
        return try await Task.detached(priority: .userInitiated) { () -> URL? in
            if FileManager.default.fileExists(atPath: to.path) { return to }
            let file = try EnvironmentFile(reading: from)
            guard file.has(name) else { return nil }
            try file.extract(name, to: to)
            return to
        }.value
    }

    func plan(of e: ReceivedEnvironment) async throws -> PlanOverlay? {
        guard let u = try await open("plan.json", of: e) else { return nil }
        return try await Task.detached { try JSONDecoder().decode(PlanOverlay.self, from: Data(contentsOf: u)) }.value
    }

    func delete(_ e: ReceivedEnvironment) async throws {
        #if os(macOS)
        try FileManager.default.trashItem(at: e.file, resultingItemURL: nil)
        #else
        try FileManager.default.removeItem(at: e.file)
        #endif
        try? FileManager.default.removeItem(at: caches.appending(path: e.id))
        await load()
    }

    /// Two people may each have a "yard": an environment is told apart by its id and the moment it was made.
    nonisolated static func key(_ m: EnvironmentManifest) -> String {
        let raw = m.id + "-" + (m.createdAt ?? "")
        let safe = String(raw.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "-" })
        return safe.hasPrefix("-") ? "e" + safe : safe
    }

    nonisolated private static func list(_ folder: URL) -> [ReceivedEnvironment] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == EnvironmentFile.pathExtension }.compactMap { u in
            guard let f = try? EnvironmentFile(reading: u) else { return nil }
            let v = try? u.resourceValues(forKeys: keys)
            return ReceivedEnvironment(id: u.deletingPathExtension().lastPathComponent, file: u, manifest: f.manifest,
                                       received: v?.contentModificationDate ?? .distantPast, size: v?.fileSize ?? 0)
        }
        .sorted { $0.received > $1.received }
    }
}
