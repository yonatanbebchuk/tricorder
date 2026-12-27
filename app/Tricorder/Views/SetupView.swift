import AppKit
@preconcurrency import House
import SwiftUI

/// Shown until the app knows where the pipeline runs or has an environment someone sent to show.
struct SetupView: View {
    @Environment(Workspace.self) private var ws

    var body: some View {
        HouseWelcome("Tricorder", tag: "") {
            VStack(spacing: House.Space.md) {
                HouseWelcomeButton("Choose the tricorder folder") { choose() }
                    .help("The checkout, with tricorder/, scripts/ and the .venv that ./setup.sh made")
                HouseTextLink("Use another Mac") { HouseSidebarState.shared.openSettings(at: SettingsMap.pipeline) }
            }
        } foot: {
            HouseTextLink("Open an environment someone sent") { ws.chooseReceived() }
        }
        .dropDestination(for: URL.self) { urls, _ in ws.dropped(urls) { _ in } }
    }

    private func choose() {
        if let url = ProjectFolder.choose() { ws.setRoot(url) }
    }
}

@MainActor enum ProjectFolder {
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use this folder"
        panel.message = "Choose the tricorder checkout"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
