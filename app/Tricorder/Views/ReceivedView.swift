@preconcurrency import House
import SwiftUI

/// An environment someone sent: to look at and to send on. It is not in the pipeline's record and nothing here runs on it.
struct ReceivedView: View {
    @Environment(Workspace.self) private var ws
    let environment: ReceivedEnvironment
    @State private var contents = ReceivedContents()
    @State private var plan = false
    @State private var photo = false
    @State private var selected: String?
    @State private var leaving: ReceivedEnvironment?

    var body: some View {
        HousePage { m in
            ThingHeader(name: environment.manifest.name)
            stage.frame(height: 520).framed().wide(m)
            ReceivedDetails(environment: environment, contents: contents, selected: $selected)
        }
        .housePageControls {
            if contents.plan != nil {
                HouseBarChoice(selection: $plan, options: [HouseBarOption(false, icon: "cube.transparent", help: "The model"), HouseBarOption(true, icon: "map", help: "The plan")])
                if plan, contents.photo != nil { HouseBarButton(icon: "photo", help: "The ground's picture under the drawing", active: photo) { photo.toggle() } }
            }
            ShareLink(item: environment.file) { Image(systemName: "square.and.arrow.up").font(.system(size: House.Icon.bar)).foregroundStyle(House.Ink.text).frame(width: House.Bar.control, height: House.Bar.control).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Send it on")
            HouseBarMenu(icon: "ellipsis", help: "More") {
                if let sheet = contents.sheet { Button("Open the PDF") { ws.openFile(sheet) } }
                Button("Show in Finder") { ws.reveal(environment.file) }
                Divider()
                Button("Move to Trash…", role: .destructive) { leaving = environment }
            }
        }
        .trashQuestion($leaving) { $0.manifest.name } says: { _ in "The file you received goes to the Trash." } delete: { e in Task { await ws.deleteReceived(e) } }
        .task { await contents.load(environment, from: ws.library) }
    }

    @ViewBuilder private var stage: some View {
        if let problem = contents.problem { HouseEmpty(problem) }
        else if plan, let p = contents.plan { ReceivedPlan(plan: p, photo: contents.photo, layers: photo ? [.photo, .boundary, .dimensions, .openings, .measurements] : [.drawing, .parts]) }
        else if let model = contents.model { ModelViewer(url: model, outline: environment.manifest.things?.first { $0.id == selected }?.outline) }
        else { HouseWaiting("Opening").frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}
