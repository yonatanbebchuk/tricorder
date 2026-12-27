@preconcurrency import House
import SwiftUI

/// Sending an environment: it is made into one file, and then it goes the way anything goes from a Mac. What goes along
/// is said before it is sent, since a place someone lives in is in it.
struct ShareSheet: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let request: ShareRequest
    @State private var file: EnvironmentFile?
    @State private var problem: String?
    @State private var attempt = 0

    private var env: EnvironmentRecord? { ws.environment(request.envId) }

    var body: some View {
        VStack(alignment: .leading, spacing: House.Space.md) {
            HStack(spacing: 0) {
                Text("Share \(env?.env.name ?? "the environment")").font(House.Face.display(House.Face.otherName)).foregroundStyle(House.Ink.selected).lineLimit(2)
                HouseWhy(text: "The file opens in Tricorder on an iPhone or a Mac, and Simulacra takes it in as a world. Your footage, the photos, the camera's path and your notes stay here.")
            }
            if let file {
                let m = file.manifest
                VStack(alignment: .leading, spacing: 0) {
                    HouseFact("Made from", m.asset.name)
                    HouseFact("Holds", ["the model", file.has("plan.json") ? "the plan" : nil, (m.things ?? []).isEmpty ? nil : Format.count(m.things!.count, "named thing")].compactMap { $0 }.joined(separator: ", "))
                    HouseFact("Scale", m.scaleLine)
                    HouseFact("Size", Format.size((try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
                }
                .padding(.horizontal, -House.Row.inset)
                if !m.metric { Warning(text: "Without a site plan it has no true scale, and Simulacra cannot take it in.") }
            } else if let problem {
                HouseState(.bad, "The file could not be made", note: problem)
            } else {
                HouseWaiting(ws.remote.map { "Making the file on \($0.label)" } ?? "Making the file")
            }
            HStack(spacing: House.Space.sm) {
                Spacer(minLength: House.Space.sm)
                HouseTextLink(file == nil ? "Cancel" : "Done") { dismiss() }
                if let file {
                    HouseWordButton("Show in Finder") { ws.reveal(file.url) }
                    ShareLink(item: file.url) { Text("Send") }.buttonStyle(HouseWordStyle(strong: true))
                } else if problem != nil {
                    HouseWordButton("Try again", strong: true) { problem = nil; attempt += 1 }
                }
            }
            .padding(.top, House.Space.xs)
        }
        .padding(House.Space.xl)
        .frame(width: 460)
        .background(House.Ink.windowGround)
        .houseEscape { dismiss() }
        .task(id: attempt) {
            do {
                let url = try await ws.export(request)
                file = try await Task.detached { try EnvironmentFile(reading: url) }.value   // what the reader will see, read back
            } catch { problem = error.localizedDescription }
        }
    }
}
