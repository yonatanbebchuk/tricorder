@preconcurrency import House
import SceneKit
import SwiftUI

/// SCNScene is not Sendable; the box only carries it from the loader to the main actor.
private struct SceneBox: @unchecked Sendable {
    let scene: SCNScene
}

/// One decoded scene per file, shared by every viewer that shows it. Loading a preview decodes its textures (tens of MB
/// each) and uploads them to the GPU; doing that once per page visit is what makes a viewer heavy.
@MainActor
enum SceneCache {
    #if os(macOS)
    static let maxPreviewBytes = 400 << 20, kept = 3
    #else
    static let maxPreviewBytes = 250 << 20, kept = 1
    #endif
    private static var scenes: [String: SCNScene] = [:]
    private static var loading: [String: Task<SceneBox?, Never>] = [:]

    static func key(_ url: URL) -> String {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        return "\(url.path)@\(mtime)"
    }

    static func scene(for url: URL) async -> SCNScene? {
        let k = key(url)
        if let s = scenes[k] { return s }
        if loading[k] == nil {
            loading[k] = Task.detached(priority: .userInitiated) { () -> SceneBox? in
                guard let s = try? SCNScene(url: url, options: [.checkConsistency: false]) else { return nil }
                let ambient = SCNNode()
                ambient.light = SCNLight()
                ambient.light?.type = .ambient
                ambient.light?.intensity = 350
                s.rootNode.addChildNode(ambient)
                frameCamera(s)
                return SceneBox(scene: s)
            }
        }
        let box = await loading[k]?.value
        loading[k] = nil
        guard let box else { return nil }
        while scenes.count >= kept, let oldest = scenes.keys.first { scenes[oldest] = nil }   // a few previews at most in memory
        scenes[k] = box.scene
        return box.scene
    }
}

/// Photogrammetry meshes carry stray fragments far from the site; framing the whole bounding box makes the site tiny.
/// This looks at the 5th–95th percentile of the vertices instead, from above and slightly in front.
nonisolated private func frameCamera(_ scene: SCNScene) {
    var xs: [Float] = [], ys: [Float] = [], zs: [Float] = []
    scene.rootNode.enumerateHierarchy { node, _ in
        guard let g = node.geometry, let src = g.sources(for: .vertex).first, src.bytesPerComponent == 4, src.componentsPerVector >= 3 else { return }
        let m = node.simdWorldTransform
        let n = src.vectorCount, step = max(1, n / 20_000)
        src.data.withUnsafeBytes { buf in
            guard let base = buf.baseAddress else { return }
            for i in Swift.stride(from: 0, to: n, by: step) {
                let p = base + i * src.dataStride + src.dataOffset
                let v = m * SIMD4<Float>(p.loadUnaligned(as: Float.self), p.loadUnaligned(fromByteOffset: 4, as: Float.self), p.loadUnaligned(fromByteOffset: 8, as: Float.self), 1)
                xs.append(v.x); ys.append(v.y); zs.append(v.z)
            }
        }
    }
    guard xs.count > 10 else { return }
    func band(_ a: [Float]) -> (Float, Float) {
        let s = a.sorted()
        return (s[Int(Float(s.count - 1) * 0.05)], s[Int(Float(s.count - 1) * 0.95)])
    }
    let (x0, x1) = band(xs), (y0, y1) = band(ys), (z0, z1) = band(zs)
    let center = SIMD3<Float>((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
    let extent = max(x1 - x0, z1 - z0, y1 - y0, 1)
    let cam = SCNNode()
    cam.name = "PreviewCamera"
    cam.camera = SCNCamera()
    cam.camera?.zNear = 0.05
    cam.camera?.zFar = Double(extent) * 60
    cam.camera?.fieldOfView = 50
    cam.simdPosition = center + SIMD3<Float>(0, extent * 0.9, extent * 1.15)
    cam.simdLook(at: center)
    scene.rootNode.addChildNode(cam)
}

/// A thing outlined over the model: its footprint at the ground and, when it has a height, at its top. Scene coordinates.
struct SceneOutline: Hashable, Sendable {
    var points: [SIMD3<Float>]
    var closed: Bool
    var top: Float?
    var hex: String
}

/// Orbitable 3D view of a USDZ preview (the decimated, textured mesh the pipeline exports).
struct ModelViewer: View {
    let url: URL
    var outline: SceneOutline? = nil
    @State private var scene: SCNScene?
    @State private var failed = false
    @State private var wanted = false
    @State private var resetToken = 0

    private var size: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    private var tooBig: Bool { size > SceneCache.maxPreviewBytes && !wanted }

    var body: some View {
        ZStack {
            if let scene {
                SceneKitView(scene: scene, resetToken: resetToken, outline: outline)
                    .overlay(alignment: .bottomTrailing) {
                        Button { resetToken += 1 } label: {
                            HouseIcon(name: "scope").padding(House.Space.xs)
                                .background(RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous).fill(House.Ink.windowGround.opacity(0.85)))
                        }
                        .buttonStyle(.plain).padding(House.Space.sm)
                        .help("Back to the first view").accessibilityLabel("Back to the first view")
                    }
            } else if failed {
                HouseEmpty("The model could not be read.")
            } else if tooBig {
                HouseEmpty("This model is large (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))).", action: "Load it") { wanted = true }
            } else {
                HouseWaiting("Loading the model")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: SceneCache.key(url) + (wanted ? "!" : "")) {
            scene = nil; failed = false
            if tooBig { return }
            if let s = await SceneCache.scene(for: url) { scene = s } else { failed = true }
        }
    }
}

#if os(macOS)
typealias PlatformRepresentable = NSViewRepresentable
#else
typealias PlatformRepresentable = UIViewRepresentable
#endif

struct SceneKitView: PlatformRepresentable {
    let scene: SCNScene
    var resetToken = 0
    var outline: SceneOutline? = nil

    @MainActor final class Coordinator {
        var home: SCNMatrix4?
        var token = 0
        var outline: SceneOutline?
        var drawn: SCNNode?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    #if os(macOS)
    func makeNSView(context: Context) -> SCNView { make() }
    func updateNSView(_ v: SCNView, context: Context) { update(v, context.coordinator) }
    static func dismantleNSView(_ v: SCNView, coordinator: Coordinator) { drop(v, coordinator) }
    #else
    func makeUIView(context: Context) -> SCNView { make() }
    func updateUIView(_ v: SCNView, context: Context) { update(v, context.coordinator) }
    static func dismantleUIView(_ v: SCNView, coordinator: Coordinator) { drop(v, coordinator) }
    #endif

    private func make() -> SCNView {
        let v = SCNView()
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = true
        v.antialiasingMode = .multisampling2X
        v.backgroundColor = .clear
        v.rendersContinuously = false
        v.preferredFramesPerSecond = 60
        v.defaultCameraController.interactionMode = .orbitTurntable
        v.defaultCameraController.inertiaEnabled = true
        return v
    }

    private func update(_ v: SCNView, _ c: Coordinator) {
        if v.scene !== scene {
            v.scene = scene
            v.pointOfView = scene.rootNode.childNode(withName: "PreviewCamera", recursively: false)
            c.home = v.pointOfView?.transform
            c.token = resetToken
        } else if c.token != resetToken, let home = c.home, let cam = v.pointOfView {
            c.token = resetToken
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.5
            cam.transform = home
            SCNTransaction.commit()
        }
        if c.outline != outline {
            c.outline = outline
            c.drawn?.removeFromParentNode()
            c.drawn = outline.map(Self.node)
            if let n = c.drawn { scene.rootNode.addChildNode(n) }
        }
    }

    /// Dropped with the page: the GPU's copy of the scene, and the outline, since the scene itself is kept for the next page.
    private static func drop(_ v: SCNView, _ c: Coordinator) {
        c.drawn?.removeFromParentNode()
        v.scene = nil
    }

    private static func node(_ o: SceneOutline) -> SCNNode {
        let n = o.points.count
        var v = o.points
        var lines: [Int32] = []
        func ring(from start: Int) {
            guard n > 1 else { return }
            for i in 0..<(o.closed && n > 2 ? n : n - 1) { lines += [Int32(start + i), Int32(start + (i + 1) % n)] }
        }
        ring(from: 0)
        if let top = o.top {
            v += o.points.map { SIMD3<Float>($0.x, top, $0.z) }
            ring(from: n)
            for i in 0..<n { lines += [Int32(i), Int32(n + i)] }
        }
        let out = SCNNode()
        guard !lines.isEmpty else { return out }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v.map { SCNVector3($0.x, $0.y, $0.z) })],
                            elements: [SCNGeometryElement(indices: lines, primitiveType: .line)])
        let m = SCNMaterial()
        let color = Color(hex: o.hex)
        #if os(macOS)
        m.diffuse.contents = NSColor(color)
        #else
        m.diffuse.contents = UIColor(color)
        #endif
        m.lightingModel = .constant
        m.readsFromDepthBuffer = false
        g.materials = [m]
        out.geometry = g
        out.renderingOrder = 10
        return out
    }
}
