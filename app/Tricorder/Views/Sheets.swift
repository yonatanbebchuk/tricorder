@preconcurrency import House
import SwiftUI
import UniformTypeIdentifiers

private func suggestedName(_ url: URL) -> String {
    url.deletingPathExtension().lastPathComponent.replacing(/[_-]+/, with: " ")
}

/// What a form says while it works: the transfer to the other Mac, or its own word.
private struct WorkingLine: View {
    @Environment(Workspace.self) private var ws
    let message: String
    var body: some View {
        if let t = ws.transferStatus ?? (message.isEmpty ? nil : message) { HouseWaiting(t).padding(.horizontal, House.Row.inset) }
    }
}

/// Settings folded under one word, since most of the time they are right as they are.
struct FoldedSettings<Content: View>: View {
    var title = "Settings"
    @ViewBuilder var content: () -> Content
    var body: some View { HouseSteps(folded: title) { VStack(alignment: .leading, spacing: 0) { content() } }.padding(.leading, House.Row.inset) }
}

// MARK: new environment

struct NewEnvironmentSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    var initialVideo: URL?

    @State private var name = ""
    @State private var video: URL?
    @State private var fps = 2.0
    @State private var maxFrames = 400
    @State private var hdr = "auto"
    @State private var reconstruct = true
    @State private var settings = RunSettings()
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        HouseForm(title: "New environment", keep: "Create", canKeep: !name.trimmingCharacters(in: .whitespaces).isEmpty && !busy, width: 520, save: create, cancel: { dismiss() }) {
            HouseFactField(label: "Name", prompt: "Backyard", text: $name, autofocus: true)
            DropPlace(symbol: "video", prompt: "Drop a video of it here, or choose one", chosen: video?.lastPathComponent, types: [.movie, .video, .quickTimeMovie, .mpeg4Movie], accepts: ManifestStore.videoExtensions,
                      clear: { video = nil }) { if let u = $0.first { choose(u) } }
            if video != nil {
                HouseFormLine("Then") { HouseCheck("Make a model of it right away", isOn: $reconstruct) }
                FoldedSettings {
                    FrameSettingsForm(fps: $fps, maxFrames: $maxFrames, hdr: $hdr)
                    if reconstruct { ReconstructSettingsForm(settings: $settings) }
                }
            }
            WorkingLine(message: message)
        }
        .task { if let v = initialVideo { choose(v) } }
    }

    private func choose(_ url: URL) {
        video = url
        if name.isEmpty { name = suggestedName(url) }
    }

    private func create() {
        busy = true
        message = "Creating it"
        Task {
            guard let env = await ws.createEnvironment(name: name.trimmingCharacters(in: .whitespaces)) else { busy = false; message = ""; return }
            if let video {
                message = "Adding the video"
                _ = await ws.createRecording(env: env, video: video, name: suggestedName(video),
                                             frames: FrameSettings(fps: fps, maxFrames: maxFrames, hdr: hdr),
                                             reconstruct: reconstruct ? settings : nil, label: "")
            }
            busy = false
            dismiss()
        }
    }
}

// MARK: new recording

enum RecordingKind: String, CaseIterable, Identifiable {
    case video, photos, measurements
    var id: String { rawValue }
    var label: String { switch self { case .video: "Video"; case .photos: "Photos"; case .measurements: "Measurements" } }
}

struct NewRecordingSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let envId: String
    var initialVideo: URL?

    @State private var kind: RecordingKind
    @State private var items: [MeasurementItem] = []
    @State private var north: MeasurementNorth?
    @State private var inbox: [VideoFile] = []
    @State private var video: URL?
    @State private var name = ""
    @State private var fps = 2.0
    @State private var maxFrames = 400
    @State private var hdr = "auto"
    @State private var reconstruct = true
    @State private var settings = RunSettings()
    @State private var label = ""
    @State private var photos: [URL] = []
    @State private var busy = false
    @State private var message = ""

    init(envId: String, initialVideo: URL? = nil, measurements: Bool = false) {
        self.envId = envId
        self.initialVideo = initialVideo
        _kind = State(initialValue: measurements ? .measurements : .video)
    }

    private var place: String { ws.environment(envId)?.env.name ?? "the environment" }
    private var canKeep: Bool {
        guard !busy else { return false }
        switch kind { case .video: return video != nil; case .photos: return !photos.isEmpty; case .measurements: return !items.isEmpty }
    }

    var body: some View {
        HouseForm(title: "Add to \(place)", keep: "Add", canKeep: canKeep, width: kind == .measurements ? 980 : 520, save: save, cancel: { dismiss() }) {
            HouseFormLine("Kind") {
                HouseBarChoice(selection: $kind, options: RecordingKind.allCases.map { HouseBarOption($0, $0.label) })
            }
            HouseFactField(label: "Name", prompt: kind == .video ? "Walk at noon" : kind == .photos ? "Close-ups of the shed" : "Tape, Saturday", text: $name)
            switch kind {
            case .video: videoFields
            case .photos:
                DropPlace(symbol: "photo.on.rectangle", prompt: "Drop photos or a folder of them here, or choose", chosen: photos.isEmpty ? nil : Format.count(photos.count, "photo"),
                          types: [.image, .folder], accepts: nil, clear: { photos = [] }) { addPhotos($0) }
            case .measurements:
                if let env = ws.environment(envId) {
                    ScrollView { MeasurementsEditor(env: env, items: $items, north: $north).padding(.horizontal, House.Row.inset) }.frame(height: 620)
                }
            }
            WorkingLine(message: message)
        }
        .task {
            if let v = initialVideo { choose(v) }
            await ws.refreshInbox()
            inbox = ws.inbox
        }
    }

    @ViewBuilder private var videoFields: some View {
        DropPlace(symbol: "video", prompt: "Drop a video here, or choose one", chosen: video?.lastPathComponent, types: [.movie, .video, .quickTimeMovie, .mpeg4Movie], accepts: ManifestStore.videoExtensions,
                  clear: { video = nil }) { if let u = $0.first { choose(u) } }
        if !inbox.isEmpty {
            HouseFormLine("Or from") {
                HouseChoice(title: "The data folder") { ForEach(inbox) { v in Button("\(v.url.lastPathComponent), \(Format.size(v.size))") { choose(v.url) } } }
            }
        }
        HouseFormLine("Then") { HouseCheck("Make a model of it right away", isOn: $reconstruct) }
        FoldedSettings {
            FrameSettingsForm(fps: $fps, maxFrames: $maxFrames, hdr: $hdr)
            if reconstruct {
                ReconstructSettingsForm(settings: $settings)
                HouseFactField(label: "Label", prompt: "For the run, if you like", text: $label)
            }
        }
    }

    private func choose(_ url: URL) {
        video = url
        if name.isEmpty { name = suggestedName(url) }
    }

    private func addPhotos(_ urls: [URL]) {
        var found: [URL] = []
        for u in urls {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let inside = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                found += inside.filter { ManifestStore.imageExtensions.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                if name.isEmpty { name = u.lastPathComponent }
            } else if ManifestStore.imageExtensions.contains(u.pathExtension.lowercased()) {
                found.append(u)
            }
        }
        photos += found.filter { !photos.contains($0) }
    }

    private func save() {
        busy = true
        Task {
            let ok: Bool
            switch kind {
            case .video:
                guard let video else { busy = false; return }
                message = "Copying the video"
                ok = await ws.createRecording(env: envId, video: video, name: name.isEmpty ? suggestedName(video) : name,
                                              frames: FrameSettings(fps: fps, maxFrames: maxFrames, hdr: hdr), reconstruct: reconstruct ? settings : nil, label: label)
            case .photos:
                message = "Copying the photos"
                ok = await ws.createPhotosRecording(env: envId, files: photos, name: name.isEmpty ? Format.count(photos.count, "photo") : name)
            case .measurements:
                message = "Saving"
                ok = await ws.createMeasurementRecording(env: envId, name: name.isEmpty ? "Measurements" : name, items: items, north: north)
            }
            busy = false
            message = ""
            if ok { dismiss() }
        }
    }
}

// MARK: a place to drop files

/// Where files are dropped or chosen: one quiet line on a tag's wash, and what was chosen in its place.
struct DropPlace: View {
    let symbol: String
    let prompt: String
    let chosen: String?
    let types: [UTType]
    let accepts: Set<String>?          // the extensions it takes; nil takes what it is given
    let clear: () -> Void
    let take: ([URL]) -> Void
    @State private var over = false
    @State private var choosing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous)
        HStack(spacing: House.Space.sm) {
            HouseIcon(name: symbol, ink: chosen == nil ? House.Ink.quiet : House.Ink.selected)
            Text(chosen ?? prompt).font(.line).foregroundStyle(chosen == nil ? House.Ink.text : House.Ink.selected).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if chosen != nil { RemoveButton(help: "Take it out", action: clear) }
        }
        .padding(.horizontal, House.Space.md)
        .frame(height: 56)
        .background(shape.fill(over ? House.Ink.selectedFill : House.Ink.tagFill))
        .contentShape(shape)
        .onTapGesture { choosing = true }
        .dropDestination(for: URL.self) { urls, _ in
            let good = accepts.map { a in urls.filter { a.contains($0.pathExtension.lowercased()) } } ?? urls
            if !good.isEmpty { take(good) }
            return !good.isEmpty
        } isTargeted: { over = $0 }
        .fileImporter(isPresented: $choosing, allowedContentTypes: types, allowsMultipleSelection: accepts == nil) { r in
            if case .success(let u) = r { take(u) }
        }
        .padding(.horizontal, House.Row.inset).padding(.vertical, House.Space.xs)
        .accessibilityAddTraits(.isButton)
    }
}
