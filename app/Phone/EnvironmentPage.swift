@preconcurrency import House
import QuickLook
import SwiftUI

/// One environment: the model to turn about, or its plan, and under it what is there. The model also opens in the room,
/// at its true size when it has one, through the system's own viewer.
struct EnvironmentPage: View {
    @Environment(ReceivedLibrary.self) private var library
    let environment: ReceivedEnvironment
    @State private var contents = ReceivedContents()
    @State private var face: Face = ProcessInfo.processInfo.environment["TRICORDER_FACE"] == "plan" ? .plan : .model
    @State private var photo = false
    @State private var selected: String?
    @State private var looking: URL?
    @State private var whole = false

    enum Face: Hashable { case model, plan }

    private var outline: SceneOutline? { environment.manifest.things?.first { $0.id == selected }?.outline }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: House.Space.lg) {
                Group { if whole { Color.clear } else { stage } }.frame(height: 380).framed()   // the full screen has a viewer of its own
                if contents.plan != nil {
                    Picker("Show", selection: $face) { Text("Model").tag(Face.model); Text("Plan").tag(Face.plan) }.pickerStyle(.segmented)
                }
                ReceivedDetails(environment: environment, contents: contents, selected: $selected)
                if let sheet = contents.sheet {
                    Button { looking = sheet } label: { HouseGroupRow("Plan as a PDF", icon: "doc.richtext") }.buttonStyle(HouseGroupRowStyle())
                        .padding(.horizontal, -House.Group.inset)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, House.Space.md)
        }
        .background(House.Ink.windowGround)
        .navigationTitle(environment.manifest.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if face == .plan, contents.photo != nil {
                    Button(photo ? "Drawing alone" : "Show the ground", systemImage: photo ? "photo.fill" : "photo") { photo.toggle() }
                }
                if let model = contents.model { Button("See it in the room", systemImage: "arkit") { looking = model } }
                Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { whole = true }
                ShareLink(item: environment.file) { Label("Send", systemImage: "square.and.arrow.up") }
            }
        }
        .quickLookPreview($looking)
        .fullScreenCover(isPresented: $whole) {
            NavigationStack {
                stage.ignoresSafeArea(edges: .bottom).background(House.Ink.windowGround)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { whole = false } } }
            }
            .tint(House.Ink.selected)
        }
        .task { await contents.load(environment, from: library) }
    }

    @ViewBuilder private var stage: some View {
        if let problem = contents.problem {
            HouseEmpty(problem)
        } else if face == .plan, let plan = contents.plan {
            Movable { ReceivedPlan(plan: plan, photo: contents.photo, layers: photo ? [.photo, .boundary, .dimensions, .openings, .measurements] : [.grid, .boundary, .dimensions, .openings, .measurements, .parts]) }
        } else if let model = contents.model {
            ModelViewer(url: model, outline: outline)
        } else {
            HouseWaiting("Opening").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Something drawn, that two fingers bring nearer and one moves; a double tap puts it back.
private struct Movable<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        let near = min(8, max(1, scale * pinch))
        content()
            .scaleEffect(near)
            .offset(x: offset.width + drag.width, y: offset.height + drag.height)
            .contentShape(Rectangle())
            .gesture(MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }
                .onEnded { v in scale = min(8, max(1, scale * v.magnification)); if scale == 1 { offset = .zero } })
            // at its first size a drag belongs to the page, which scrolls
            .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }
                .onEnded { v in offset = CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height) },
                     isEnabled: scale > 1)
            .onTapGesture(count: 2) { withAnimation(House.Motion.settle) { scale = 1; offset = .zero } }
            .clipped()
    }
}
