@preconcurrency import House
import SwiftUI

struct RecordingsView: View {
    @Environment(Workspace.self) private var ws
    let record: EnvironmentRecord

    var body: some View {
        Group {
            if record.recordings.isEmpty {
                HouseEmpty("No recordings yet. Film a slow walk of the place and drop the video here.", action: "Add a recording") { ws.requestNewRecording(env: record.id) }
            } else {
                HousePage { _ in
                    let r = record.recordings.reversed()
                    section("Footage", r.filter(\.rec.isFootage), why: "Frames are taken from a video once and shared by every run on it.")
                    section("Measurements", r.filter(\.isMeasurements), why: "Two points on a frame or on the model and the length between them, taped on site. They give a plan its true scale.")
                    section("Marks", r.filter { $0.isMarks && !$0.isGenerated })
                    section("Inventories", r.filter(\.isGenerated), why: "What the pipeline named by itself on a model.")
                }
            }
        }
        .housePageControls { HouseBarButton(icon: "video.badge.plus", help: "Add a recording (⇧⌘N)") { ws.requestNewRecording(env: record.id) } }
        .dropDestination(for: URL.self) { urls, _ in ws.dropped(urls) { ws.requestNewRecording(env: record.id, video: $0) } }
    }

    @ViewBuilder private func section(_ title: String, _ items: [RecordingRecord], why: String? = nil) -> some View {
        if !items.isEmpty { HouseSection(title, why: why, hanging: true) { RecordingRows(env: record, recordings: items) } }
    }
}

struct RunsView: View {
    @Environment(Workspace.self) private var ws
    let record: EnvironmentRecord

    private var canRun: Bool { !record.recordings.isEmpty || !record.assets.isEmpty }

    var body: some View {
        Group {
            if record.runs.isEmpty {
                if canRun { HouseEmpty("No runs yet.", action: "New run") { ws.requestNewRun(env: record.id) } }
                else { HouseEmpty("No runs yet. A run needs a recording first.", action: "Add a recording") { ws.requestNewRecording(env: record.id) } }
            } else {
                HousePage { _ in
                    let runs = Array(record.runs.reversed()), working = runs.filter { $0.isRunning || $0.run.isQueued }
                    if !working.isEmpty { HouseSection("Working", hanging: true) { RunRows(env: record, runs: working) } }
                    let rest = runs.filter { r in !working.contains { $0.id == r.id } }
                    if !rest.isEmpty { HouseSection("Finished", hanging: true) { RunRows(env: record, runs: rest) } }
                }
            }
        }
        .housePageControls { HouseBarButton(icon: "play", help: "New run (⇧⌘R)") { ws.requestNewRun(env: record.id) }.disabled(!canRun) }
    }
}

struct AssetsView: View {
    @Environment(Workspace.self) private var ws
    let record: EnvironmentRecord

    var body: some View {
        Group {
            if record.assets.isEmpty {
                HouseEmpty("No assets yet. A scan of a recording makes the first model.")
            } else {
                HousePage { m in
                    HouseSection("Now") { CurrentAssets(env: record).wide(m, 960) }
                    if !record.historicalAssets.isEmpty {
                        HouseSection("Earlier", why: "Each was followed by a newer one of its kind.", hanging: true) { AssetRows(env: record, assets: record.historicalAssets) }
                    }
                }
            }
        }
        .housePageControls { HouseBarButton(icon: "square.and.arrow.up", help: "Share the environment (⇧⌘S)") { ws.requestShare(env: record.id) }.disabled(record.assets.isEmpty) }
    }
}
