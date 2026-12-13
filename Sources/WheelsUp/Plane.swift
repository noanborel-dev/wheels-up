import FlightCore
import ModelIO
import SceneKit
import SceneKit.ModelIO
import SwiftUI

/// Real aircraft models (see Models/CREDITS.md), lit and shadowed over the map.
enum PlaneScene {
    private static var cache: [String: SCNNode] = [:]
    private static let lock = NSLock()

    static var folder: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Models"), FileManager.default.fileExists(atPath: r.path) { return r }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Models")
    }

    /// Half the height of the live view in scene units. Wider than the 9 a plane alone needs, so the trails have room to fade.
    static let room = 12.0

    /// The airframe, nose toward -z, centred, scaled so an airliner is about 11 units long.
    static func craft(_ plane: Airframe) -> SCNNode {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[plane.id] { return c.clone() }
        let node = SCNNode()
        let asset = MDLAsset(url: folder.appendingPathComponent(plane.id + ".obj"))
        asset.loadTextures()
        let scene = SCNScene(mdlAsset: asset)
        for child in scene.rootNode.childNodes { node.addChildNode(child) }
        node.enumerateHierarchy { n, _ in
            for m in n.geometry?.materials ?? [] {
                m.lightingModel = .blinn
                m.isDoubleSided = true
                m.specular.contents = NSColor(white: 0.35, alpha: 1)
                m.shininess = 0.4
                m.transparency = 1
                m.diffuse.mipFilter = .linear
            }
        }
        let (lo, hi) = node.boundingBox
        let biggest = max(hi.x - lo.x, hi.z - lo.z)
        let s = 11 * plane.size / max(Double(biggest), 0.001)
        node.scale = SCNVector3(s, s, s)
        let holder = SCNNode()
        holder.addChildNode(node)
        holder.addChildNode(extras(for: plane, around: node, in: holder))
        cache[plane.id] = holder
        return holder.clone()
    }

    /// How much of the screen a plane's outline takes for its longest side: 1 for a square outline, about 0.64 for
    /// Concorde, which is long and narrow. Used to show every plane at the same apparent size.
    static func footprint(_ plane: Airframe) -> Double {
        guard let body = craft(plane).childNodes.first else { return 1 }      // the airframe alone, without lights and trails
        let (lo, hi) = body.boundingBox
        let w = Double(hi.x - lo.x), l = Double(hi.z - lo.z)
        return (w * l).squareRoot() / max(w, l, 0.001)
    }

    /// Where each plane's engines sit, as shares of half the wingspan (sideways) and half the length (back from the middle).
    private static let engines: [String: [(x: Double, z: Double)]] = [
        "b787": [(-0.33, -0.02), (0.33, -0.02)],
        "concorde": [(-0.42, 0.62), (0.42, 0.62)],
        "global": [(-0.12, 0.42), (0.12, 0.42)],
        "g550": [(-0.12, 0.42), (0.12, 0.42)],
        "pc12": [],
    ]

    /// Navigation lights on the wingtips and tail, and the vapour trails behind the engines.
    private static func extras(for plane: Airframe, around body: SCNNode, in holder: SCNNode) -> SCNNode {
        let extras = SCNNode(); extras.name = "extras"
        // the real wingtips: the points of the model farthest out to each side
        var left = SCNVector3(0, 0, 0), right = SCNVector3(0, 0, 0), back = SCNVector3(0, 0, 0)
        body.enumerateHierarchy { n, _ in
            guard let src = n.geometry?.sources(for: .vertex).first, src.usesFloatComponents, src.bytesPerComponent == 4 else { return }
            src.data.withUnsafeBytes { raw in
                for i in stride(from: 0, to: src.vectorCount, by: 3) {      // every third point is plenty
                    let at = src.dataOffset + i * src.dataStride
                    guard at + 12 <= raw.count else { break }
                    let v = SCNVector3(CGFloat(raw.load(fromByteOffset: at, as: Float32.self)), CGFloat(raw.load(fromByteOffset: at + 4, as: Float32.self)), CGFloat(raw.load(fromByteOffset: at + 8, as: Float32.self)))
                    let w = n.convertPosition(v, to: holder)
                    if w.x < left.x { left = w }
                    if w.x > right.x { right = w }
                    if w.z > back.z { back = w }
                }
            }
        }
        func lamp(_ colour: NSColor, at spot: SCNVector3, name: String) {
            let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = colour; m.blendMode = .add; m.writesToDepthBuffer = false
            let core = SCNNode(geometry: SCNSphere(radius: 0.09)); core.geometry!.materials = [m]
            let halo = SCNNode(geometry: SCNSphere(radius: 0.32)); halo.geometry!.materials = [m]; halo.opacity = 0.22
            let node = SCNNode(); node.name = name; node.position = spot
            node.addChildNode(core); node.addChildNode(halo)
            extras.addChildNode(node)
        }
        lamp(NSColor(red: 1, green: 0.15, blue: 0.12, alpha: 1), at: left, name: "port")
        lamp(NSColor(red: 0.15, green: 1, blue: 0.3, alpha: 1), at: right, name: "starboard")
        lamp(.white, at: SCNVector3(0, back.y, back.z), name: "strobe")      // on the centre line, at the very back

        let half = (span: Double(right.x - left.x) / 2, length: Double(back.z) )
        let fade = SCNMaterial(); fade.lightingModel = .constant; fade.isDoubleSided = true; fade.writesToDepthBuffer = false
        fade.diffuse.contents = streak
        let trails = SCNNode(); trails.name = "trails"; trails.opacity = 0
        for e in engines[plane.id] ?? [] {
            let long = 9.0, strip = SCNPlane(width: 0.34, height: long)
            strip.materials = [fade]
            let n = SCNNode(geometry: strip)
            n.eulerAngles.x = -.pi / 2
            n.position = SCNVector3(e.x * half.span, Double(left.y) * 0.5, e.z * half.length + 0.6 + long / 2)
            trails.addChildNode(n)
        }
        extras.addChildNode(trails)
        return extras
    }

    /// White that thins out to nothing along its length.
    private static let streak: NSImage = {
        let img = NSImage(size: NSSize(width: 8, height: 256))
        img.lockFocus()
        NSGradient(colorsAndLocations: (NSColor(white: 1, alpha: 0), 0), (NSColor(white: 1, alpha: 0.35), 0.55), (NSColor(white: 1, alpha: 0.7), 0.95), (NSColor(white: 1, alpha: 0), 1))?
            .draw(in: NSRect(x: 0, y: 0, width: 8, height: 256), angle: 90)
        img.unlockFocus()
        return img
    }()

    static func warm(_ plane: Airframe) { DispatchQueue.global(qos: .utility).async { _ = craft(plane) } }

    /// pitch: the map camera's tilt in degrees (0 = straight down). lift: 0 on the runway, 1 at cruise.
    static func scene(_ plane: Airframe, pitch: Double, lift: Double, shadow: Bool = true) -> (SCNScene, SCNNode) {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        let craft = craft(plane)
        craft.name = "craft"
        scene.rootNode.addChildNode(craft)
        craft.childNode(withName: "strobe", recursively: true)?.runAction(.repeatForever(.sequence([.fadeOpacity(to: 1, duration: 0.04), .wait(duration: 0.08), .fadeOpacity(to: 0, duration: 0.04), .wait(duration: 1.3)])))

        if shadow {
            // the same airframe pressed flat, darkened and blurred
            let shade = PlaneScene.craft(plane)
            let dark = SCNMaterial()
            dark.lightingModel = .constant
            dark.diffuse.contents = NSColor.black
            shade.childNode(withName: "extras", recursively: false)?.removeFromParentNode()
            shade.enumerateHierarchy { n, _ in if let g = n.geometry?.copy() as? SCNGeometry { g.materials = [dark]; n.geometry = g } }
            shade.scale = SCNVector3(1, 0.002, 1)
            let ground = SCNNode()
            ground.addChildNode(shade)
            ground.name = "ground"
            if let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 3]) { ground.filters = [blur] }
            place(ground, lift: lift)
            scene.rootNode.addChildNode(ground)
        }

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 820
        sun.eulerAngles = SCNVector3(-1.05, 0.55, 0)
        scene.rootNode.addChildNode(sun)
        let sky = SCNNode()
        sky.light = SCNLight()
        sky.light!.type = .ambient
        sky.light!.intensity = 430
        sky.light!.color = NSColor(red: 0.86, green: 0.9, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(sky)

        let cam = SCNNode()
        cam.name = "cam"
        cam.camera = SCNCamera()
        cam.camera!.usesOrthographicProjection = true
        cam.camera!.orthographicScale = 9
        cam.camera!.zNear = 1; cam.camera!.zFar = 200
        scene.rootNode.addChildNode(cam)
        aim(cam, pitch: pitch)
        return (scene, cam)
    }

    /// The shadow lies on the ground the plane's real height below it, thrown to one side by the sun.
    /// `h` runs from 0 on the runway to 1 at the height where the shadow is gone (about 25 seconds into the climb).
    /// It drifts off to the side, getting smaller and fainter all the way, and is a speck by the time it vanishes.
    static func place(_ ground: SCNNode, lift h: Double) {
        let a = max(0, min(1, h)), d = a * 9
        let small = 1 - 0.8 * a
        ground.scale = SCNVector3(small, 1, small)
        ground.opacity = 0.42 * (1 - a * a)
        ground.position = SCNVector3(0.08 + d * 0.5, -0.3 - d, 0.1 + d * 0.3)
    }

    static func aim(_ cam: SCNNode, pitch: Double, yaw: Double = 0) {
        let p = pitch * .pi / 180
        cam.position = SCNVector3(40 * sin(p) * sin(yaw), 40 * cos(p), 40 * sin(p) * cos(yaw))
        cam.eulerAngles = SCNVector3(-(Double.pi / 2 - p), yaw, 0)
    }

    static func snapshot(_ plane: Airframe, pitch: Double, lift: Double, nose: Double = 0, yaw: Double = 0, zoom: Double = 9, shadow: Bool = true, trails: Bool = false, size: CGSize) -> NSImage {
        let (scene, cam) = scene(plane, pitch: pitch, lift: lift, shadow: shadow)
        if trails { scene.rootNode.childNode(withName: "trails", recursively: true)?.opacity = 1 }
        cam.camera!.orthographicScale = zoom
        if let craft = scene.rootNode.childNode(withName: "craft", recursively: false) {
            craft.eulerAngles.x = nose * .pi / 180
        }
        aim(cam, pitch: pitch, yaw: yaw)
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        r.scene = scene
        r.pointOfView = cam
        return r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }
}

struct PlaneView: NSViewRepresentable {
    var plane: Airframe
    var pitch: Double
    var lift: Double
    var bank = 0.0      // degrees, right wing down positive
    var nose = 0.0      // degrees, nose up positive
    var air = 0.0       // height above the ground in scene units
    var yaw = 0.0       // degrees the nose has swung right of where the camera looks
    var fps = 60
    /// When set, the plane works out its own pose, size and place for each frame from the clock and the view's
    /// width-to-height ratio, and the numbers above are only the starting pose.
    var drive: (@Sendable (Date, Double) -> Frame)?

    /// Everything one frame needs. `scale` is half the view's height in scene units; `rise` moves the plane up the screen.
    struct Frame { var pose: Holder.Pose; var scale: Double; var rise: Double; var opacity: Double }

    /// The plane's frame at any moment of a flight, for a window `aspect` times as wide as it is high.
    @MainActor static func driver(for flight: Flight) -> @Sendable (Date, Double) -> Frame {
        let room = PlaneScene.room, shape = PlaneScene.footprint(flight.plane)
        // a plane's longest side is 11 x size scene units; `units` is the share of a 2 x room square that it fills
        let units = 11 * flight.plane.size / (2 * room)
        let f = flight.profile, r = flight.route
        return { date, aspect in
            let p = flight.progress(at: date)
            // True to scale against the runway while low. Every plane looks the same size in the air: its outline covers
            // about a third of the window, Concorde and the little Pilatus alike; that floor only matters once it is up.
            // All as shares of the window height.
            let trueSide = f.planeShare(at: p) * 1.25 / units
            let least = min(min(aspect, 1) * 0.34 / shape, 0.52) / units
            let side = min(max(trueSide, least), 0.62 / units)
            let s = f.covered(at: p), ahead = min(1, s + 1.5 / max(r.lengthKm, 1))
            let bank = max(-25, min(25, Route.turn(from: r.heading(at: s), to: r.heading(at: ahead)) * 3.2))
            // how far gone the shadow is: on the ground at 0, vanished by 520 m up, about 25 seconds after liftoff
            let pose = Holder.Pose(pitch: f.pitch(at: p), air: f.altitudeM(at: p) / 520, nose: f.noseUp(at: p), yaw: flight.chase(at: date).yaw, bank: bank)
            // the map swings from its turn over the airport onto the runway first; the plane appears as it settles
            let seen = max(0, min(1, date.timeIntervalSince(flight.start) - 1.6))
            return Frame(pose: pose, scale: room / max(side, 0.001), rise: 0.18 * room * f.surge(at: p), opacity: seen)
        }
    }

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling2X
        v.delegate = context.coordinator
        v.allowsCameraControl = false
        v.isPlaying = true
        build(v, context)
        return v
    }

    func updateNSView(_ v: SCNView, context: Context) {
        if context.coordinator.id != plane.id { build(v, context) }
        // Only leave the numbers here. The plane's own drawing loop picks them up before its next frame, so the app
        // never waits for a frame that is still being drawn (when the Mac is busy that wait froze the map too).
        v.preferredFramesPerSecond = fps
        context.coordinator.drive = drive
        if drive == nil { context.coordinator.set(Holder.Pose(pitch: pitch, air: air, nose: nose, yaw: yaw, bank: bank)) }
    }

    private func build(_ v: SCNView, _ context: Context) {
        let (scene, cam) = Self.stage(plane, pitch: pitch, lift: lift)
        v.scene = scene
        v.pointOfView = cam
        context.coordinator.id = plane.id
    }

    /// The scene as the live view shows it.
    static func stage(_ plane: Airframe, pitch: Double, lift: Double) -> (SCNScene, SCNNode) {
        let (scene, cam) = PlaneScene.scene(plane, pitch: pitch, lift: lift)
        cam.camera!.orthographicScale = PlaneScene.room
        // the airframe is never perfectly still: a slow roll of a degree or two, inside a node that banks in turns
        if let craft = scene.rootNode.childNode(withName: "craft", recursively: false) {
            let holder = SCNNode()
            holder.name = "bank"
            scene.rootNode.addChildNode(holder)
            holder.addChildNode(craft)
            let roll = SCNAction.sequence([.rotateTo(x: 0, y: 0, z: 0.03, duration: 3.4), .rotateTo(x: 0, y: 0, z: -0.03, duration: 3.4)])
            roll.timingMode = .easeInEaseOut
            craft.runAction(.repeatForever(roll))
        }
        return (scene, cam)
    }

    /// One frame of a flight as the live view would draw it, `seconds` after the doors close. For checking without a screen.
    @MainActor static func still(_ flight: Flight, after seconds: Double, size: CGSize) -> NSImage {
        var f = flight
        let length = flight.seconds
        f.start = Date().addingTimeInterval(-seconds); f.end = f.start.addingTimeInterval(length)
        let (scene, cam) = stage(f.plane, pitch: 30, lift: 0)
        let holder = Holder()
        holder.drive = driver(for: f)
        let r = SCNRenderer(device: nil, options: nil)
        r.scene = scene; r.pointOfView = cam
        holder.aspect = Double(size.width / size.height)
        holder.renderer(r, updateAtTime: 0)
        return r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    }

    func makeCoordinator() -> Holder { Holder() }
    final class Holder: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
        struct Pose { var pitch = 0.0, air = 0.0, nose = 0.0, yaw = 0.0, bank = 0.0 }
        var id: String?
        private var pose = Pose(), fresh = false
        private let lock = NSLock()

        func set(_ p: Pose) { lock.lock(); pose = p; fresh = true; lock.unlock() }

        var drive: (@Sendable (Date, Double) -> Frame)? {
            get { lock.lock(); defer { lock.unlock() }; return driver }
            set { lock.lock(); driver = newValue; lock.unlock() }
        }
        private var driver: (@Sendable (Date, Double) -> Frame)?
        var aspect: Double?      // only for stills, which have no view to measure

        func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
            lock.lock(); var p = pose; let go = fresh, driver = driver; fresh = false; lock.unlock()
            guard let root = renderer.scene?.rootNode else { return }
            let port = renderer.currentViewport
            let frame = driver?(Date(), aspect ?? (port.height > 0 ? Double(port.width / port.height) : 1.6))
            if let frame { p = frame.pose } else if !go { return }
            if let cam = root.childNode(withName: "cam", recursively: false) {
                PlaneScene.aim(cam, pitch: p.pitch)
                if let frame {
                    cam.camera?.orthographicScale = frame.scale
                    cam.simdPosition -= cam.simdWorldUp * Float(frame.rise)      // camera down, plane up the screen
                }
            }
            if let g = root.childNode(withName: "ground", recursively: false) {
                PlaneScene.place(g, lift: p.air)
                g.eulerAngles.y = -p.yaw * .pi / 180      // the shadow turns with the plane
                if let frame { g.opacity *= CGFloat(frame.opacity) }
            }
            if let frame { root.childNode(withName: "bank", recursively: false)?.opacity = CGFloat(frame.opacity) }
            if let b = root.childNode(withName: "bank", recursively: false) {
                b.eulerAngles = SCNVector3(p.nose * .pi / 180, -p.yaw * .pi / 180, -p.bank * .pi / 180)
                b.position.y = 0
                // vapour trails only form high up: nothing below about 3 km, full by 6 km
                b.childNode(withName: "trails", recursively: true)?.opacity = CGFloat(max(0, min(1, (p.air - 6) / 6)))
            }
        }
    }
}

/// Small side-on pictures of each aircraft for the picker, rendered once in the background.
@MainActor
final class Thumbs: ObservableObject {
    static let shared = Thumbs()
    @Published var images: [String: NSImage] = [:]
    @Published var sides: [String: NSImage] = [:]     // seen side-on, nose to the left
    private var started = false

    func load() {
        guard !started else { return }
        started = true
        DispatchQueue.global(qos: .userInitiated).async {
            for plane in Airframe.all {
                let img = PlaneScene.snapshot(plane, pitch: 74, lift: 0, yaw: 2.25, zoom: 3.7 * max(plane.size, 0.7), shadow: false, size: CGSize(width: 320, height: 150))
                let side = Thumbs.side(plane)
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.3)) { self.images[plane.id] = img; self.sides[plane.id] = side } }
            }
        }
    }
}

extension Thumbs {
    static func side(_ plane: Airframe) -> NSImage {
        PlaneScene.snapshot(plane, pitch: 83, lift: 0, yaw: -1.42, zoom: 3.4 * max(plane.size, 0.7), shadow: false, size: CGSize(width: 360, height: 130))
    }
}

/// The hangar, down the right-hand side of the idle screen: your plane is lit, the others wait in the half-light.
/// The choice sticks, so most days you never touch it.
struct PlaneColumn: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var thumbs = Thumbs.shared
    var chosen: Airframe
    @Namespace private var ring
    @State private var hover: String?
    @State private var tall: CGFloat = 0

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Airframe.all) { plane in
                let on = plane == chosen
                VStack(spacing: 0) {
                    ZStack {
                        if let img = thumbs.sides[plane.id] { Image(nsImage: img).resizable().scaledToFit().transition(.opacity) }
                    }
                    .frame(width: 190, height: 60)
                    .scaleEffect(on ? 1.06 : 0.9)
                    HStack(spacing: 6) {
                        Text(plane.name).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Text("\(Int(plane.cruiseKmh)) km/h").font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                            .matchedGeometryEffect(id: "on", in: ring)
                    }
                }
                .opacity(on ? 1 : (hover == plane.id ? 0.9 : 0.6))
                .contentShape(Rectangle())
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h ? plane.id : (hover == plane.id ? nil : hover) } }
            }
        }
        .padding(10)
        .fixedSize(horizontal: true, vertical: false)
        .background(GeometryReader { g in Color.clear.onAppear { tall = g.size.height }.onChange(of: g.size.height) { _, h in tall = h } })
        .contentShape(Rectangle())
        // press anywhere and slide: the plane under the pointer becomes yours, with a tick each time it changes
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            let n = Airframe.all.count, row = max(tall - 20, 1) / CGFloat(n)
            let plane = Airframe.all[max(0, min(n - 1, Int((g.location.y - 10) / row)))]
            guard plane != chosen else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { model.fly(plane) }
        })
        .glass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onAppear { thumbs.load() }
    }
}

/// The plane list tucked small at the side once a flight is being planned. Point at it and it opens to full size.
struct PlaneDrawer: View {
    var chosen: Airframe
    @State private var open = false

    var body: some View {
        PlaneColumn(chosen: chosen)
            .scaleEffect(open ? 1 : 0.42, anchor: .trailing)
            .opacity(open ? 1 : 0.85)
            .onHover { h in
                if h != open { Feedback.tick() }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { open = h }
            }
    }
}

/// Choose the aircraft. This comes first, because its speed sets how far the block reaches.
struct PlaneRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var thumbs = Thumbs.shared
    var chosen: Airframe
    @Namespace private var ring

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Airframe.all) { plane in
                let on = plane == chosen
                VStack(spacing: 2) {
                    ZStack {
                        if let img = thumbs.images[plane.id] {
                            Image(nsImage: img).resizable().scaledToFit().transition(.opacity)
                        }
                    }
                    .frame(width: 104, height: 46)
                    .scaleEffect(on ? 1.08 : 0.92)
                    Text(plane.name).font(.system(size: 11, weight: .semibold))
                    Text("\(Int(plane.cruiseKmh)) km/h").font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 6).padding(.vertical, 6)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.85), lineWidth: 1.5))
                            .matchedGeometryEffect(id: "on", in: ring)
                    }
                }
                .opacity(on ? 1 : 0.7)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { model.fly(plane) } }
            }
        }
        .padding(5)
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { thumbs.load() }
    }
}
