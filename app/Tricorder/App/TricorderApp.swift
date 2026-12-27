@preconcurrency import House
import SwiftUI

@main
struct TricorderApp: App {
    @State private var workspace = Workspace()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(workspace)
                .environment(workspace.library)
                .tint(House.Ink.selected)   // the system's own controls stand in the house's ink
                .frame(minWidth: 1000, minHeight: 660)
                .onAppear { DebugHooks.run(workspace) }
                .onOpenURL { url in Task { await workspace.receive(url) } }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])   // a file opens in the window there is
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New environment…") { workspace.requestNewEnvironment() }
                    .keyboardShortcut("n").disabled(workspace.root == nil)
                Button("Add recording…") { if let e = workspace.selectedEnvironment { workspace.requestNewRecording(env: e.id) } }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(workspace.selectedEnvironment == nil)
                Button("New run…") { if let e = workspace.selectedEnvironment { workspace.requestNewRun(env: e.id) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(workspace.selectedEnvironment == nil)
                Divider()
                Button("Open an environment…") { workspace.chooseReceived() }
                    .keyboardShortcut("o")
                Button("Share the environment…") { if let e = workspace.selectedEnvironment { workspace.requestShare(env: e.id) } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(workspace.selectedEnvironment?.assets.isEmpty ?? true)
            }
            CommandGroup(after: .toolbar) {
                Button("Home") { workspace.goHome() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                Button("Refresh") { Task { await workspace.refresh() } }
                    .keyboardShortcut("r")
                Button("Show the project in Finder") { if let r = workspace.root { workspace.reveal(r) } }
                    .disabled(workspace.root == nil)
            }
            HouseSidebarCommands()   // Settings… and the sidebar
        }
    }
}
