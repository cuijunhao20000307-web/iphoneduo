import SwiftUI
import UIKit
import SceneKit
import ARKit
import AVFoundation
import UniformTypeIdentifiers
import simd
import VRMKit
import VRMSceneKit

@main struct PocketRoomApp: App {
    var body: some Scene { WindowGroup { RoomScreen().preferredColorScheme(.dark) } }
}
struct RoomScreen: View {
    @StateObject private var room = RoomEngine()
    @State private var settings = true
    @State private var importing = false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    RenderSurface(room: room, upper: true).frame(height: geo.size.height * 0.5)
                    RenderSurface(room: room, upper: false).frame(height: geo.size.height * 0.5)
                }
                .ignoresSafeArea()
                .gesture(DragGesture().onChanged { v in
                    if !room.tracking {
                        room.eye = SIMD3(Float(v.translation.width) * 0.0005, 0.22 - Float(v.translation.height) * 0.0004, 0.34)
                        room.updateViews()
                    }
                })
                VStack(alignment: .trailing, spacing: 10) {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { settings.toggle() } } label: {
                        Image(systemName: settings ? "xmark" : "slider.horizontal.3").font(.system(size: 19, weight: .medium)).padding(13).background(.ultraThinMaterial, in: Circle())
                    }.accessibilityLabel("Settings")
                    if settings {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Pocket Room").font(.title2.bold())
                            Text(room.status).font(.caption).foregroundStyle(.secondary)
                            Toggle("Face tracking", isOn: Binding(get: { room.tracking }, set: { room.setTracking($0) }))
                            Text("Fold angle · \(Int(room.angle))°").font(.caption)
                            Slider(value: $room.angle, in: 85...175).onChange(of: room.angle) { _, _ in room.updateViews() }
                            Text("Screen width · \(Int(room.width * 1000)) mm").font(.caption)
                            Slider(value: $room.width, in: 0.09...0.19).onChange(of: room.width) { _, _ in room.updateViews() }
                            Button("Recenter viewer") { room.recenter() }
                            Button("Import VRM / USDZ") { importing = true }
                            Button("Rotate avatar 180°") { room.flip() }
                            Button("Restore demo character") { room.restore() }
                            Text("Drag the scene to preview parallax without camera access.").font(.caption2).foregroundStyle(.secondary)
                        }.padding(18).frame(maxWidth: 310).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                    }
                }.padding()
            }
            .onAppear { room.resize(aspect: Float(geo.size.height / max(geo.size.width, 1) / 2)) }
            .onChange(of: geo.size) { _, s in room.resize(aspect: Float(s.height / max(s.width, 1) / 2)) }
        }
        .ignoresSafeArea()
        .persistentSystemOverlays(.hidden)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result { case .success(let urls): if let url = urls.first { room.load(url) }; case .failure(let error): room.status = error.localizedDescription }
        }
        .onChange(of: phase) { _, value in if value != .active { room.setTracking(false) } }
    }
}
struct RenderSurface: UIViewRepresentable {
    let room: RoomEngine
    let upper: Bool
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        view.scene = room.scene
        view.pointOfView = upper ? room.upperCamera : room.lowerCamera
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true
        view.rendersContinuously = true
        return view
    }
    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.scene = room.scene
        uiView.pointOfView = upper ? room.upperCamera : room.lowerCamera
    }
}
struct Panel {
    let a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>
    func apply(eye: SIMD3<Float>, camera: SCNNode) {
        let r = simd_normalize(b-a), u = simd_normalize(c-a), n = simd_normalize(simd_cross(r,u))
        let va = a-eye, vb = b-eye, vc = c-eye
        let d = -simd_dot(va,n)
        guard d > 0.015 else { return }
        let near: Float = 0.008, far: Float = 4
        let l = simd_dot(r,va)*near/d, right = simd_dot(r,vb)*near/d
        let bottom = simd_dot(u,va)*near/d, top = simd_dot(u,vc)*near/d
        let p = simd_float4x4(columns: (
            SIMD4(2*near/(right-l),0,0,0),
            SIMD4(0,2*near/(top-bottom),0,0),
            SIMD4((right+l)/(right-l),(top+bottom)/(top-bottom),-(far+near)/(far-near),-1),
            SIMD4(0,0,-2*far*near/(far-near),0)))
        camera.simdTransform = simd_float4x4(columns: (SIMD4(r,0),SIMD4(u,0),SIMD4(n,0),SIMD4(eye,1)))
        camera.camera?.projectionTransform = SCNMatrix4(p)
    }
}
final class RoomEngine: NSObject, ObservableObject, ARSessionDelegate {
    @Published var angle: Double = 100
    @Published var width: Double = 0.145
    @Published var tracking = false
    @Published var status = "Demo · local rendering"
    var scene = SCNScene()
    let upperCamera = SCNNode(), lowerCamera = SCNNode()
    var eye = SIMD3<Float>(0,0.22,0.34)
    private var baseline: SIMD3<Float>?
    private var aspect: Float = 0.72
    private var avatar = SCNNode()
    private var head: SCNNode?
    private var headRest: Float = 0
    private var facing: Float = 0
    private let session = ARSession()
    private var timer: Timer?
    private var lastFrame = Date.distantPast
    private var trackingRequest = 0
    override init() {
        super.init()
        for camera in [upperCamera,lowerCamera] {
            camera.camera = SCNCamera(); camera.camera?.zNear = 0.008; camera.camera?.zFar = 4
        }
        session.delegate = self
        session.delegateQueue = .main
        restore()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0/30, repeats: true) { [weak self] _ in self?.tick() }
    }
    deinit { timer?.invalidate(); session.pause() }
    func resize(aspect: Float) { self.aspect = max(0.25, min(1.8, aspect)); updateViews() }
    func updateViews() {
        let w = Float(width)/2, h = Float(width)*aspect
        let a = Float(angle) * .pi/180
        Panel(a: SIMD3(-w,0,0), b: SIMD3(w,0,0), c: SIMD3(-w,h*sin(a),h*cos(a))).apply(eye: eye,camera: upperCamera)
        Panel(a: SIMD3(-w,0,h), b: SIMD3(w,0,h), c: SIMD3(-w,0,0)).apply(eye: eye,camera: lowerCamera)
        head?.eulerAngles.y = headRest + max(-0.55,min(0.55,eye.x*5))
    }
    func recenter() { baseline = nil; eye = SIMD3(0,0.22,0.34); updateViews() }
    func setTracking(_ enabled: Bool) {
        trackingRequest += 1
        let request = trackingRequest
        guard enabled else { session.pause(); tracking = false; recenter(); return }
        guard ARFaceTrackingConfiguration.isSupported else { status = "Face tracking unavailable; drag to preview"; return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self = self, self.trackingRequest == request else { return }
                guard allowed else { self.status = "Camera permission denied"; return }
                self.recenter()
                let config = ARFaceTrackingConfiguration()
                config.maximumNumberOfTrackedFaces = 1
                self.session.run(config, options: [.resetTracking,.removeExistingAnchors])
                self.lastFrame = Date(); self.tracking = true; self.status = "Face tracking active · on-device"
            }
        }
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard tracking, let face = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked else { return }
        let local = simd_inverse(frame.camera.transform) * face.transform
        let p = SIMD3(local.columns.3.x,local.columns.3.y,-local.columns.3.z)
        guard p.z > 0.1, p.z < 1.5 else { return }
        if baseline == nil { baseline = p }
        guard let baseline = baseline else { return }
        let delta = p-baseline
        let target = SIMD3(max(-0.16,min(0.16,delta.x)),max(0.10,min(0.40,0.22+delta.y)),max(0.18,min(0.65,0.34+delta.z)))
        eye += (target-eye)*0.18; lastFrame = Date(); updateViews()
    }
    func session(_ session: ARSession, didFailWithError error: Error) { setTracking(false); status = error.localizedDescription }
    func sessionWasInterrupted(_ session: ARSession) { setTracking(false); status = "Camera interrupted; enable tracking again" }
    private func tick() {
        if tracking && Date().timeIntervalSince(lastFrame)>1.0 { eye += (SIMD3<Float>(0,0.22,0.34)-eye)*0.06 }
        updateViews()
    }
    func flip() { facing += .pi; avatar.eulerAngles.y = facing }
    private func install(_ newScene: SCNScene, model: SCNNode, modelHead: SCNNode?) {
        upperCamera.removeFromParentNode(); lowerCamera.removeFromParentNode()
        scene = newScene
        scene.rootNode.addChildNode(upperCamera); scene.rootNode.addChildNode(lowerCamera)
        avatar = model; head = modelHead; headRest = modelHead?.eulerAngles.y ?? 0; facing = 0
        scene.background.contents = UIColor(red:0.07,green:0.09,blue:0.12,alpha:1)
        let floor = SCNNode(geometry: SCNFloor()); floor.position.y = -0.002
        floor.geometry?.firstMaterial?.diffuse.contents = UIColor(red:0.19,green:0.23,blue:0.27,alpha:1)
        (floor.geometry as? SCNFloor)?.reflectivity = 0.09; scene.rootNode.addChildNode(floor)
        for i in -7...7 {
            let line = SCNNode(geometry: SCNBox(width: 0.0004,height:0.0003,length:0.8,chamferRadius:0)); line.position = SCNVector3(Float(i)*0.025,0,0); line.geometry?.firstMaterial?.diffuse.contents = UIColor(white:0.35,alpha:1); scene.rootNode.addChildNode(line)
            let row = SCNNode(geometry: SCNBox(width:0.8,height:0.0003,length:0.0004,chamferRadius:0)); row.position = SCNVector3(0,0,Float(i)*0.025); row.geometry?.firstMaterial?.diffuse.contents = UIColor(white:0.35,alpha:1); scene.rootNode.addChildNode(row)
        }
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient; ambient.light?.intensity = 600; scene.rootNode.addChildNode(ambient)
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional; key.light?.intensity = 1100; key.eulerAngles = SCNVector3(-0.7,0.5,0); key.light?.castsShadow = true; key.light?.shadowMapSize = CGSize(width:1024,height:1024); key.light?.orthographicScale = 0.6; scene.rootNode.addChildNode(key)
        updateViews(); objectWillChange.send()
    }
    func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let loaded: SCNScene; let model: SCNNode; var neck: SCNNode?
            switch url.pathExtension.lowercased() {
            case "vrm":
                let s = try VRMSceneLoader(vrm: VRM(data: Data(contentsOf: url))).loadScene()
                loaded = s; model = s.vrmNode
                neck = s.vrmNode.humanoid.node(for: .neck)
            case "usdz", "scn":
                loaded = try SCNScene(url: url, options: nil); model = SCNNode()
                for child in loaded.rootNode.childNodes { model.addChildNode(child) }; loaded.rootNode.addChildNode(model)
                neck = model.childNode(withName: "Head", recursively: true)
            default: status = "Choose a VRM, USDZ or SCN model"; return
            }
            let (lo,hi) = model.boundingBox
            let height = hi.y-lo.y
            guard height.isFinite, height > 0.00001 else { status = "Model has invalid bounds"; return }
            let scale = 0.105/height
            model.scale = SCNVector3(scale,scale,scale)
            model.position = SCNVector3(-(hi.x+lo.x)*scale/2,-lo.y*scale,-0.035-(hi.z+lo.z)*scale/2)
            install(loaded,model:model,modelHead:neck)
            status = "Loaded · \(url.lastPathComponent)"
        } catch { status = "Import failed: \(error.localizedDescription)" }
    }
    func restore() {
        let s = SCNScene(), body = SCNNode(), h = SCNNode()
        s.rootNode.addChildNode(body); body.position.z = -0.035
        func part(_ g: SCNGeometry,_ color: UIColor,_ pos: SCNVector3,_ parent: SCNNode) -> SCNNode {
            let n = SCNNode(geometry:g); n.position = pos; g.firstMaterial?.diffuse.contents = color; parent.addChildNode(n); return n
        }
        let violet = UIColor(red:0.43,green:0.32,blue:0.72,alpha:1), skin = UIColor(red:1,green:0.83,blue:0.73,alpha:1)
        _ = part(SCNCapsule(capRadius:0.014,height:0.045),violet,SCNVector3(0,0.048,0),body)
        for x: Float in [-0.009,0.009] { _ = part(SCNCapsule(capRadius:0.005,height:0.035),UIColor(white:0.25,alpha:1),SCNVector3(x,0.018,0),body); _ = part(SCNBox(width:0.012,height:0.007,length:0.019,chamferRadius:0.003),violet,SCNVector3(x,0.0035,0.004),body) }
        for x: Float in [-0.018,0.018] { let arm = part(SCNCapsule(capRadius:0.004,height:0.033),violet,SCNVector3(x,0.048,0),body); arm.eulerAngles.z = x > 0 ? 0.18 : -0.18 }
        h.position.y = 0.081; body.addChildNode(h)
        _ = part(SCNSphere(radius:0.018),violet,SCNVector3(0,0,-0.003),h)
        let face = part(SCNSphere(radius:0.015),skin,SCNVector3(0,-0.002,0.004),h); face.scale = SCNVector3(0.9,1,0.8)
        for x: Float in [-0.0055,0.0055] { let e = part(SCNSphere(radius:0.0028),UIColor(white:0.12,alpha:1),SCNVector3(x,0,0.015),h); e.scale.y = 1.35; _ = part(SCNSphere(radius:0.0009),.white,SCNVector3(x-0.0005,0.0008,0.017),h) }
        _ = part(SCNSphere(radius:0.0016),UIColor.systemPink,SCNVector3(0,-0.006,0.015),h)
        body.runAction(.repeatForever(.sequence([.moveBy(x:0,y:0.001,z:0,duration:1.7),.moveBy(x:0,y:-0.001,z:0,duration:1.7)])))
        install(s,model:body,modelHead:h); status = "Demo character · import your own model"
    }
}
