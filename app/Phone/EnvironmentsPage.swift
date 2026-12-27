@preconcurrency import House
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// The environment file, as Info.plist declares it.
    static let tricorderEnvironment = UTType(exportedAs: "com.yonatanbebchuk.tricorder.environment")
}

/// Every environment on this phone, newest first.
struct EnvironmentsPage: View {
    @Environment(ReceivedLibrary.self) private var library
    let receive: (URL) -> Void
    @State private var choosing = false
    @State private var leaving: ReceivedEnvironment?
    @State private var problem: String?

    var body: some View {
        Group {
            if library.all.isEmpty {
                if library.loaded { HouseEmpty("Environments sent to you are kept here.", action: "Open a file") { choosing = true } }
                else { Color.clear }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: House.Page.gap) {
                        ForEach(library.all) { e in
                            NavigationLink(value: e.id) { EnvironmentTile(environment: e) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    ShareLink(item: e.file) { Label("Send", systemImage: "square.and.arrow.up") }
                                    Button("Delete", systemImage: "trash", role: .destructive) { leaving = e }
                                }
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, House.Space.md)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(House.Ink.windowGround)
        .navigationTitle("Environments")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button("Open a file", systemImage: "plus") { choosing = true } }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.tricorderEnvironment]) { r in
            switch r {
            case .success(let url): receive(url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .confirmationDialog("Delete \(leaving?.manifest.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible, presenting: leaving) { e in
            Button("Delete from this iPhone", role: .destructive) {
                Task { do { try await library.delete(e) } catch { problem = error.localizedDescription } }
            }
        }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
    }
}

private struct EnvironmentTile: View {
    @Environment(ReceivedLibrary.self) private var library
    let environment: ReceivedEnvironment
    @State private var cover: URL?

    var body: some View {
        let m = environment.manifest, n = m.thingsInOrder.count
        PictureTile(picture: cover, title: m.name,
                    line: [EnvironmentManifest.day(m.asset.createdAt), n > 0 ? "\(n) thing\(n == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: ", "), height: 200)
            .task(id: environment) { cover = try? await library.open("cover.jpg", of: environment) }
    }
}
