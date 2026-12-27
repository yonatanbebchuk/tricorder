@preconcurrency import House
import SwiftUI

/// Tricorder on the iPhone: the environments someone sent, to look at. It makes nothing and talks to no server; a file
/// comes in by AirDrop, Messages, Mail or Files, and leaves the same way.
@main
struct TricorderPhoneApp: App {
    @State private var library = ReceivedLibrary()
    @State private var path: [String] = []
    @State private var problem: String?

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                EnvironmentsPage(receive: receive)
                    .navigationDestination(for: String.self) { id in
                        if let e = library[id] { EnvironmentPage(environment: e).id("\(e.id)-\(e.received)") } else { HouseEmpty("This environment is no longer here.") }
                    }
            }
            .environment(library)
            .tint(House.Ink.selected)
            .preferredColorScheme(HouseLook.shared.appearance.scheme)
            .onOpenURL { url in receive(url) }
            .alert("Could not open it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem ?? "") }
            .task {
                await library.load()
                #if DEBUG
                // TRICORDER_OPEN=<file> takes a file in at launch, for a still in the simulator.
                if let p = ProcessInfo.processInfo.environment["TRICORDER_OPEN"] { receive(URL(filePath: p)) }
                #endif
            }
        }
    }

    private func receive(_ url: URL) {
        Task {
            do { path = [try await library.receive(url).id] } catch { problem = error.localizedDescription }
        }
    }
}
