import FlightCore
import MapKit
import SwiftUI

extension Coordinate { var cl: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) } }

/// Apple's satellite map. Idle: looks down on the home airport. Flying: follows the plane.
struct FlightMap: NSViewRepresentable {
    // Apple's terms ask that the Maps badge stays on screen in an app that is shared, so it shows by default.
    // On your own Mac you can tuck it out of sight:  defaults write local.wheelsup hideMapBadge -bool YES
    static let overhang: CGFloat = UserDefaults.standard.bool(forKey: "hideMapBadge") ? 44 : 0
    var stage: Stage
    var home: Airport
    var offers: [Airport] = []
    var pick: (Airport) -> Void = { _ in }

    func makeCoordinator() -> Driver { Driver() }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        map.showsZoomControls = false
        map.isPitchEnabled = true
        context.coordinator.map = map
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        context.coordinator.offers = offers
        context.coordinator.pick = pick
        context.coordinator.apply(stage, home: home)
    }

    @MainActor
    final class Driver: NSObject, MKMapViewDelegate {
        weak var map: MKMapView?
        private var shown: Stage?
        private var timer: Timer?
        var offers: [Airport] = []
        var pick: (Airport) -> Void = { _ in }
        private var chosenCode = ""
        private var ringKm = 0.0          // radius of the range ring as drawn right now
        private weak var routeLine: MKPolylineRenderer?
        private var mover: Timer?              // a camera move in progress
        private var styled: Int?               // the map style as last set
        private var pickLine: MKPolyline?      // the line to the destination being looked at

        // While you are working in another app the map only needs to keep up, not be silky: it moves 20 times a second
        // instead of 60, which leaves the graphics chip to the app you are actually using.
        private var beat = 0
        private func due() -> Bool {
            if NSApp.isActive { return true }
            beat += 1
            return beat % 3 == 0
        }

        // A long zoom passes through a dozen levels of detail, and the map cannot load any of them before the next
        // is asked for, so all you see is blur. Instead the view cuts to just short of where it is going, behind a
        // dark veil that lifts as soon as the ground there has drawn, and the last short stretch is a real glide.
        private var veil: NSView?
        private var veiled: Date?

        private func cover(_ map: MKMapView) {
            let v = veil ?? {
                let v = NSView(frame: map.bounds)
                v.autoresizingMask = [.width, .height]
                v.wantsLayer = true
                v.layer?.backgroundColor = NSColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 1).cgColor
                v.alphaValue = 0
                map.addSubview(v)
                veil = v
                return v
            }()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.12; v.animator().alphaValue = 1 }
            let at = Date()
            veiled = at
            // never wait long: if the map has not said it is done, lift anyway
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in if self?.veiled == at { self?.lift() } }
        }

        private func lift() {
            guard veiled != nil, let v = veil else { return }
            veiled = nil
            NSAnimationContext.runAnimationGroup { $0.duration = 0.8; $0.timingFunction = CAMediaTimingFunction(name: .easeOut); v.animator().alphaValue = 0 }
        }

        /// True when getting from one height to another would mean zooming through too many levels to load on the way.
        private func leap(_ a: Double, _ b: Double) -> Bool { max(a, b) / max(min(a, b), 1) > 30 }

        func apply(_ stage: Stage, home: Airport) {
            guard let map, stage != shown else { return }
            let was = shown
            shown = stage
            // Swiping to another destination changes one line and two tags. Nothing else on the map is touched,
            // so it never blinks: the ring, the other tags and the camera stay exactly as they are.
            if case .choosing(let d, let dest) = stage, case .choosing(let d0, let dest0)? = was, d0.plane == d.plane, d0.minutes == d.minutes {
                if dest0.code != dest.code { repoint(map, home: home, from: dest0, to: dest) }
                return
            }
            // Changing the plane or the length while circling the airport leaves the map alone.
            if case .hangar = stage, case .hangar? = was { return }
            timer?.invalidate()
            mover?.invalidate()
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations)
            if case .choosing = stage {} else { ringKm = 0; chosenCode = "" }
            switch stage {
            case .board:
                // Nothing booked: where you are in the world, seen from high up, with one tag on your airport.
                style(map, labels: false)
                map.isScrollEnabled = false; map.isZoomEnabled = false
                let pin = MKPointAnnotation(); pin.coordinate = home.coordinate.cl; pin.title = home.code
                map.addAnnotation(pin)
                let high = MKMapCamera(lookingAtCenter: home.coordinate.cl, fromDistance: 2_600_000, pitch: 0, heading: 0)
                if was == nil { map.camera = high }
                else if leap(map.camera.centerCoordinateDistance, 2_600_000) {
                    // straight to the still view from above, revealed once it has drawn: no zoom, no turn
                    cover(map)
                    map.camera = high
                } else { glide(map, to: high, seconds: 2.2) }
            case .hangar:
                // Out at the airport: a slow, quiet turn over it while you pick the plane.
                style(map, labels: false)
                map.isScrollEnabled = false; map.isZoomEnabled = false
                let c0 = map.camera, began = Date()
                let fromCentre = Coordinate(lat: c0.centerCoordinate.latitude, lon: c0.centerCoordinate.longitude)
                let far = Geo.distanceKm(fromCentre, home.coordinate) > 400 || leap(c0.centerCoordinateDistance, 6_500)
                if far { cover(map) }
                let d0 = far ? 16_000 : c0.centerCoordinateDistance, p0 = far ? 30 : Double(c0.pitch), h0 = far ? 0 : c0.heading
                let idle = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard self?.due() == true else { return }
                        let t = Date().timeIntervalSince(began)
                        let u = min(1, t / 3.2), e = u * u * (3 - 2 * u)
                        let centre = far ? home.coordinate : Geo.point(from: fromCentre, to: home.coordinate, fraction: e)
                        map.camera = MKMapCamera(lookingAtCenter: centre.cl, fromDistance: d0 * pow(6_500 / d0, e), pitch: p0 + (58 - p0) * e,
                                                 heading: (h0 + t * 2).truncatingRemainder(dividingBy: 360))
                    }
                }
                RunLoop.main.add(idle, forMode: .common)
                timer = idle
            case .choosing(let d, let dest):
                style(map, labels: true)
                map.isScrollEnabled = false; map.isZoomEnabled = false
                var pts = [home.coordinate.cl, dest.coordinate.cl]
                let line = MKGeodesicPolyline(coordinates: &pts, count: 2)
                map.addOverlay(line)
                pickLine = line
                chosenCode = dest.code
                for a in [home] + offers {
                    let pin = MKPointAnnotation(); pin.coordinate = a.coordinate.cl; pin.title = a.code
                    map.addAnnotation(pin)
                }
                // The ring is how far this plane gets in the block. It grows or shrinks to its new size.
                let reach = d.plane.rangeKm(minutes: d.minutes), from = ringKm, began = Date()
                var ring = Self.ring(around: home, km: max(from, 1))
                map.addOverlay(ring)
                if abs(from - reach) > 1 {
                    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] t in
                        Task { @MainActor in
                            guard let self else { return }
                            let u = min(1, Date().timeIntervalSince(began) / 0.6), e = 1 - pow(1 - u, 3)
                            self.ringKm = from + (reach - from) * e
                            map.removeOverlay(ring)
                            ring = Self.ring(around: home, km: max(self.ringKm, 1))
                            map.addOverlay(ring)
                            if u >= 1 { t.invalidate() }
                        }
                    }
                }
                // frame the whole disc in the part of the window the controls leave free
                let disc = MKCircle(center: home.coordinate.cl, radius: reach * 1000).boundingMapRect
                let panel = min(290, map.bounds.height * 0.42)
                // ask the map where it would look from, then fly there ourselves: its own animation cuts on long moves
                let keep = map.camera.copy() as! MKMapCamera
                map.setVisibleMapRect(disc, edgePadding: NSEdgeInsets(top: 64 + FlightMap.overhang, left: 30, bottom: panel + 10 + FlightMap.overhang, right: 30), animated: false)
                var target = map.camera.copy() as! MKMapCamera
                // A ring thousands of kilometres across wraps round the flat map the framing above is worked out on, and the
                // camera ended up over the far side of the Earth. For those, stand back from the globe above home ourselves.
                if let far = Self.globeView(home: home.coordinate, reachKm: reach) { target = far }
                map.setCamera(keep, animated: false)
                var arriving = true
                if case .choosing? = was { arriving = false }
                if arriving, leap(keep.centerCoordinateDistance, target.centerCoordinateDistance) {
                    cover(map)
                    map.camera = MKMapCamera(lookingAtCenter: target.centerCoordinate, fromDistance: target.centerCoordinateDistance * 0.7, pitch: 0, heading: 0)
                    glide(map, to: target, seconds: 2.0)
                } else { glide(map, to: target, seconds: arriving ? 1.5 : 0.55) }
            case .pass(let f):
                // Behind the boarding pass the map is already parked at the runway, so takeoff starts sharp.
                style(map, labels: false)
                map.isScrollEnabled = false; map.isZoomEnabled = false
                drawRoute(f, on: map)
                // While the pass prints, a slow full turn over the departure airport, centred on the start of the runway.
                mover?.invalidate()
                let c0 = map.camera.copy() as! MKMapCamera, began = Date(), spot = f.route.point(at: 0)
                let fromCentre = Coordinate(lat: c0.centerCoordinate.latitude, lon: c0.centerCoordinate.longitude)
                let far = Geo.distanceKm(fromCentre, spot) > 400 || leap(c0.centerCoordinateDistance, 2_400)
                if far { cover(map) }
                let d0 = far ? 7_000 : max(c0.centerCoordinateDistance, 1), p0 = far ? 35 : Double(c0.pitch), h0 = far ? f.route.heading(at: 0) - 30 : c0.heading
                let turn = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        let t = Date().timeIntervalSince(began)
                        let u = min(1, t / 3.2), e = u * u * (3 - 2 * u)
                        let centre = far ? spot : Geo.point(from: fromCentre, to: spot, fraction: e)
                        map.camera = MKMapCamera(lookingAtCenter: centre.cl, fromDistance: d0 * pow(2_400 / d0, e), pitch: p0 + (58 - p0) * e,
                                                 heading: (h0 + t * 5).truncatingRemainder(dividingBy: 360))
                    }
                }
                RunLoop.main.add(turn, forMode: .common)
                timer = turn
            case .flying(let f):
                // No labels in the air: nothing to read but the ground.
                style(map, labels: false, flat: true)
                map.isScrollEnabled = false; map.isZoomEnabled = false
                drawRoute(f, on: map)
                // coming off the turn over the airport, the view swings down onto the runway over the first moments
                if case .pass? = was { swingFrom = map.camera.copy() as? MKMapCamera; swingBegan = Date() } else { swingFrom = nil }
                follow(f, on: map)
                // every screen refresh, straight on the main run loop: no hop, no dropped steps
                let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { if self?.due() == true { self?.follow(f, on: map) } }
                }
                RunLoop.main.add(t, forMode: .common)
                timer = t
            case .landed(let f, _, _):
                // Arrived: circle the place slowly, one full turn a minute. Same imagery as the flight, so nothing reloads at touchdown.
                style(map, labels: false, flat: true)
                // start exactly where the plane stopped, on its heading, and drift to the middle of the airport
                let stop = f.route.point(at: 1), mid = f.destination.coordinate
                let began = Date(), from = f.route.heading(at: 1)
                let orbit = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard self?.due() == true else { return }
                        let t = Date().timeIntervalSince(began)
                        let rise = min(1, t / 6), ease = rise * rise * (3 - 2 * rise)
                        let centre = Geo.point(from: stop, to: mid, fraction: ease).cl
                        map.camera = MKMapCamera(lookingAtCenter: centre, fromDistance: 450 + ease * 13_500, pitch: 62,
                                                 heading: (from + t * 6).truncatingRemainder(dividingBy: 360))
                    }
                }
                RunLoop.main.add(orbit, forMode: .common)
                timer = orbit
            }
        }

        /// Changing the map's style reloads every tile, which shows as a cut, so it is only ever set when it really differs.
        /// In flight the ground is a flat photograph: the 3D ground streams in as heavy pieces, and at flying speed the
        /// map stalls waiting for them. Standing still (idle, choosing, the turn over the airport) it is 3D.
        private func style(_ map: MKMapView, labels: Bool, flat: Bool = false) {
            // 3D is the default look; flat ground is opt-in:  defaults write local.wheelsup flatGround -bool YES
            let flat = flat && UserDefaults.standard.bool(forKey: "flatGround")
            let key = (labels ? 1 : 0) + (flat ? 2 : 0)
            guard styled != key else { return }
            styled = key
            let lift: MKMapConfiguration.ElevationStyle = flat ? .flat : .realistic
            map.preferredConfiguration = labels ? MKHybridMapConfiguration(elevationStyle: lift) : MKImageryMapConfiguration(elevationStyle: lift)
        }

        private func repoint(_ map: MKMapView, home: Airport, from old: Airport, to new: Airport) {
            if let pickLine { map.removeOverlay(pickLine) }
            var pts = [home.coordinate.cl, new.coordinate.cl]
            let line = MKGeodesicPolyline(coordinates: &pts, count: 2)
            map.addOverlay(line)
            pickLine = line
            chosenCode = new.code
            // the two tags that change look are redrawn; the rest stay put
            for pin in map.annotations where pin.title == old.code || pin.title == new.code {
                map.removeAnnotation(pin)
                let fresh = MKPointAnnotation(); fresh.coordinate = pin.coordinate; fresh.title = pin.title ?? ""
                map.addAnnotation(fresh)
            }
        }

        /// Fly the camera from where it is to `target` in one eased move, every frame, with the zoom on a steady ratio.
        private func glide(_ map: MKMapView, to target: MKMapCamera, seconds: Double) {
            mover?.invalidate()
            let c0 = map.camera.copy() as! MKMapCamera, began = Date()
            let a = Coordinate(lat: c0.centerCoordinate.latitude, lon: c0.centerCoordinate.longitude)
            let b = Coordinate(lat: target.centerCoordinate.latitude, lon: target.centerCoordinate.longitude)
            let d0 = max(c0.centerCoordinateDistance, 1), d1 = max(target.centerCoordinateDistance, 1)
            let turn = Route.turn(from: c0.heading, to: target.heading), still = Geo.distanceKm(a, b) < 0.001
            let p0 = Double(c0.pitch), p1 = Double(target.pitch)
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { tm in
                MainActor.assumeIsolated {
                    let u = min(1, Date().timeIntervalSince(began) / seconds), e = u * u * (3 - 2 * u)
                    let centre = still ? b : Geo.point(from: a, to: b, fraction: e)
                    map.camera = MKMapCamera(lookingAtCenter: centre.cl, fromDistance: d0 * pow(d1 / d0, e), pitch: p0 + (p1 - p0) * e,
                                             heading: (c0.heading + turn * e + 360).truncatingRemainder(dividingBy: 360))
                    if u >= 1 { tm.invalidate() }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            mover = t
        }

        /// For a reach too big for the flat framing: a camera high enough that the whole ring is on the near side of the
        /// globe, looking a little south of home so the ring clears the cards along the bottom. Nil for shorter reaches.
        static func globeView(home: Coordinate, reachKm: Double) -> MKMapCamera? {
            guard reachKm > 2_500 else { return nil }
            let earth = 6_371.0
            let angle = reachKm / earth
            // far enough back that the ring fits the map's narrow view (about 13 degrees either side of straight ahead)
            // with room for the cards, and never so close that the ring is over the horizon
            let wide = earth * sin(min(angle, .pi / 2)) * 1.45 / 0.23 - earth * (1 - cos(min(angle, .pi / 2)))
            let over = earth * (1 / cos(min(1.38, angle * 1.15 + 0.1)) - 1)
            let height = max(wide, over)
            let centre = Geo.destination(from: home, bearing: 180, km: reachKm * 0.2)
            return MKMapCamera(lookingAtCenter: centre.cl, fromDistance: height * 1000, pitch: 0, heading: 0)
        }

        static func ring(around home: Airport, km: Double) -> MKPolygon {
            var pts = stride(from: 0.0, to: 360.0, by: 3).map { Geo.destination(from: home.coordinate, bearing: $0, km: km).cl }
            return MKPolygon(coordinates: &pts, count: pts.count)
        }

        private func drawRoute(_ f: Flight, on map: MKMapView) {
            var pts = f.route.points.map(\.cl)
            map.addOverlay(MKPolyline(coordinates: &pts, count: pts.count))
            // only the destination is tagged: a label sitting on the departure runway spoils the takeoff
            for (airport, _) in [(f.destination, 1)] {
                let pin = MKPointAnnotation()
                pin.coordinate = airport.coordinate.cl
                pin.title = airport.code
                map.addAnnotation(pin)
            }
        }

        private var swingFrom: MKMapCamera?
        private var swingBegan = Date()

        private func follow(_ f: Flight, on map: MKMapView) {
            let p = f.progress(at: Date()), s = f.profile.covered(at: p), route = f.route
            let here = route.point(at: s)
            let to = MKMapCamera(lookingAtCenter: here.cl, fromDistance: f.profile.cameraDistance(at: p),
                                 pitch: f.profile.pitch(at: p), heading: f.chase(at: Date()).heading)
            if let c0 = swingFrom {
                let u = min(1, Date().timeIntervalSince(swingBegan) / 2.4), e = u * u * (3 - 2 * u)
                if u >= 1 { swingFrom = nil }
                let a = Coordinate(lat: c0.centerCoordinate.latitude, lon: c0.centerCoordinate.longitude)
                let d0 = max(c0.centerCoordinateDistance, 1)
                map.camera = MKMapCamera(lookingAtCenter: Geo.point(from: a, to: here, fraction: e).cl,
                                         fromDistance: d0 * pow(to.centerCoordinateDistance / d0, e),
                                         pitch: Double(c0.pitch) + (Double(to.pitch) - Double(c0.pitch)) * e,
                                         heading: (c0.heading + Route.turn(from: c0.heading, to: to.heading) * e + 360).truncatingRemainder(dividingBy: 360))
            } else {
                map.camera = to
            }
            // The line ahead fades in as the wheels leave the ground, so the way forward is there for the whole climb.
            routeLine?.alpha = max(0, min(1, (f.profile.altitudeM(at: p) - 20) / 200)) * 0.75
        }

        // A blank grid means the map could not load its ground. These notes say when and why, in ~/Library/Logs/WheelsUp.log.
        func mapViewDidFailLoadingMap(_ mapView: MKMapView, withError error: Error) { note("map failed to load: \(error.localizedDescription)", mapView) }
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            if !fullyRendered { note("map drawn incomplete", mapView) }
            // the ground at the new place is on screen: lift the veil (not in the first moments, when this can still be the old view)
            if let since = veiled, Date().timeIntervalSince(since) > 0.5 { lift() }
        }

        private var lastNote = Date.distantPast
        private func note(_ what: String, _ map: MKMapView) {
            guard Date().timeIntervalSince(lastNote) > 2 else { return }     // at most one line every two seconds
            lastNote = Date()
            let c = map.camera
            let line = "\(Date().formatted(date: .numeric, time: .standard))  \(what)  distance \(Int(c.centerCoordinateDistance)) m  tilt \(Int(c.pitch))\n"
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WheelsUp.log")
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? Data(line.utf8).write(to: url) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let disc = overlay as? MKPolygon {
                // everywhere this plane can reach in the block: a soft lit disc with a fine edge
                let d = MKPolygonRenderer(polygon: disc)
                d.fillColor = NSColor.white.withAlphaComponent(0.24)
                d.strokeColor = NSColor.white.withAlphaComponent(0.75)
                d.lineWidth = 1.5
                return d
            }
            let r = MKPolylineRenderer(overlay: overlay)
            r.strokeColor = .white
            if false {
            } else {
                r.lineWidth = 1.5
                r.alpha = 0.85
                if case .flying = shown { r.alpha = 0; routeLine = r }
                if case .pass = shown { r.alpha = 0 }
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let code = (annotation.title ?? "") ?? ""
            // while choosing, every place on offer is a quiet tag you can click; the chosen one is lit
            let quiet = !chosenCode.isEmpty && code != chosenCode && offers.contains { $0.code == code }
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
            let host = PassThrough(rootView: CodeTag(code: code, quiet: quiet).frame(width: 68, height: 36))
            v.frame = CGRect(x: 0, y: 0, width: 68, height: 36)      // a generous target around a small tag
            host.frame = v.bounds
            v.addSubview(host)
            // One click picks the place at once. The map's own selection waits to rule out a double-click and misses often.
            if let a = offers.first(where: { $0.code == code }) {
                let click = TagClick { [weak self] in self?.pick(a) }
                v.addGestureRecognizer(click)
            }
            v.zPriority = quiet ? .defaultUnselected : .max
            return v
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            mapView.deselectAnnotation(annotation, animated: false)
            if let a = offers.first(where: { $0.code == ((annotation.title ?? "") ?? "") }) { pick(a) }
        }
    }
}

struct CodeTag: View {
    var code: String
    var quiet = false
    var body: some View {
        Text(code)
            .font(.system(size: quiet ? 10 : 12, weight: .bold, design: .monospaced))
            .foregroundStyle(quiet ? .white : .black)
            .padding(.horizontal, quiet ? 5 : 7).padding(.vertical, quiet ? 2 : 3)
            .background(quiet ? AnyShapeStyle(.black.opacity(0.55)) : AnyShapeStyle(.white), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(quiet ? 0.5 : 0), lineWidth: 1))
            .fixedSize()
            .frame(width: 52, height: 24)
    }
}

/// Draws SwiftUI inside a map pin but lets the click fall through to the pin itself.
/// A click on a map tag, delivered straight away.
final class TagClick: NSClickGestureRecognizer {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) {
        self.run = run
        super.init(target: nil, action: nil)
        target = self
        action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// macOS normally spends the first click on a background window just bringing it forward, so a button needs a second
/// click. This makes the window's content act on that first click too.
enum FirstClick {
    @MainActor static func enable() {
        for window in NSApp.windows {
            guard let view = window.contentView else { continue }
            let sel = #selector(NSView.acceptsFirstMouse(for:))
            guard let method = class_getInstanceMethod(NSView.self, sel) else { continue }
            let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
            class_replaceMethod(type(of: view), sel, imp_implementationWithBlock(yes), method_getTypeEncoding(method))
        }
    }
}

final class PassThrough<V: View>: NSHostingView<V> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
