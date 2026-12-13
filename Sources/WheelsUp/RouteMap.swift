import SwiftUI
import MapKit
import FlightCore

/// A small still map of the whole trip: both airports, the line between them, and where the plane is on it.
/// The map picture is fetched once; only the plane and the lit part of the line move, so it costs nothing per frame.
struct RouteMap: View {
    var flight: Flight
    var covered: Double
    @State private var picture: NSImage?

    static let size = CGSize(width: 250, height: 150)
    /// Which look to use: "map" (flat map card), "globe" (the Earth from space) or "line" (just the two airports and a line).
    nonisolated(unsafe) static var look = UserDefaults.standard.string(forKey: "tripView") ?? "map"

    @ViewBuilder var body: some View {
        switch Self.look {
        case "line": line
        case "globe": Globe(flight: flight, covered: covered)
        default: card
        }
    }

    var toGo: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(Int(flight.route.lengthKm * (1 - covered)).formatted()).monospacedDigit().contentTransition(.numericText())
            Text("km to").opacity(0.8)
            Text(flight.destination.code).font(.system(size: 22, weight: .bold, design: .rounded))
        }
        .font(.system(size: 17, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 5)
    }

    /// No map at all: where you left, where you are going, and how much of the way is behind you.
    var line: some View {
        let w = 300.0, x = w * max(0, min(1, covered))
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text(flight.origin.code).opacity(0.7)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3)).frame(width: w, height: 4)
                    Capsule().fill(.white).frame(width: x, height: 4)
                    Image(systemName: "airplane").font(.system(size: 22, weight: .bold)).offset(x: x - 12)
                        .shadow(color: .black.opacity(0.6), radius: 4)
                }
                .frame(width: w, height: 30)
                Text(flight.destination.code)
            }
            .font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 6)
            toGo
        }
    }

    @ViewBuilder var card: some View {
        let frame = Self.frame(flight.route)
        let pts = flight.route.points.map { Self.place($0.cl, in: frame) }
        let here = Self.place(flight.route.point(at: covered).cl, in: frame)
        let done = max(1, Int((Double(pts.count - 1) * max(0, min(1, covered))).rounded(.down)))
        let turn = Angle(degrees: flight.route.heading(at: covered))
        VStack(spacing: 8) {
            ZStack {
                Color(red: 0.07, green: 0.09, blue: 0.13)
                if let picture { Image(nsImage: picture).resizable().transition(.opacity) }
                Path { p in p.addLines(pts) }
                    .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                Path { p in p.addLines(Array(pts.prefix(done + 1)) + [here]) }
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if let a = pts.first { Circle().fill(.white).frame(width: 7, height: 7).position(a) }
                if let b = pts.last {
                    Circle().strokeBorder(.white, lineWidth: 2).frame(width: 10, height: 10).position(b)
                    Text(flight.destination.code).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.8), radius: 3)
                        .position(x: min(max(b.x, 22), Self.size.width - 22), y: b.y > 26 ? b.y - 14 : b.y + 15)
                }
                Image(systemName: "airplane").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .rotationEffect(turn - .degrees(90))
                    .shadow(color: .black.opacity(0.7), radius: 3)
                    .position(here)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            toGo
        }
        .task(id: flight.destination.code) { await load(frame) }
    }

    /// The piece of the world shown: the whole route with room around it, in the shape of the card.
    static func frame(_ route: Route) -> MKMapRect {
        var r = MKMapRect.null
        for c in route.points { r = r.union(MKMapRect(origin: MKMapPoint(c.cl), size: MKMapSize(width: 0, height: 0))) }
        let pad = max(r.width, r.height) * 0.22 + 1
        r = r.insetBy(dx: -pad, dy: -pad)
        let shape = Double(size.width / size.height)
        if r.width / r.height < shape { let w = r.height * shape; r = r.insetBy(dx: -(w - r.width) / 2, dy: 0) }
        else { let h = r.width / shape; r = r.insetBy(dx: 0, dy: -(h - r.height) / 2) }
        return r
    }

    static func place(_ c: CLLocationCoordinate2D, in r: MKMapRect) -> CGPoint {
        let m = MKMapPoint(c)
        return CGPoint(x: (m.x - r.minX) / r.width * size.width, y: (m.y - r.minY) / r.height * size.height)
    }

    private func load(_ frame: MKMapRect) async {
        let o = MKMapSnapshotter.Options()
        o.mapRect = frame
        o.size = Self.size
        let look = MKStandardMapConfiguration(emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        o.preferredConfiguration = look
        o.appearance = NSAppearance(named: .darkAqua)
        if let shot = try? await MKMapSnapshotter(options: o).start() {
            withAnimation(.easeOut(duration: 0.5)) { picture = shot.image }
        }
    }
}

/// The Earth seen from space, turned to face the trip, with the route and the plane drawn on it.
struct Globe: View {
    var flight: Flight
    var covered: Double
    @State private var shot: MKMapSnapshotter.Snapshot?
    static let side = 170.0

    var body: some View {
        let r = flight.route
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(Color(red: 0.05, green: 0.08, blue: 0.16))
                if let shot {
                    Image(nsImage: shot.image).resizable()
                    let at = { (c: Coordinate) -> CGPoint in let q = shot.point(for: c.cl); return CGPoint(x: q.x, y: Self.side - q.y) }
                    let pts = r.points.map(at), here = at(r.point(at: covered))
                    let done = max(1, Int((Double(pts.count - 1) * max(0, min(1, covered))).rounded(.down)))
                    Path { p in p.addLines(pts) }.stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 4]))
                    Path { p in p.addLines(Array(pts.prefix(done + 1)) + [here]) }.stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    if let a = pts.first { Circle().fill(.white).frame(width: 6, height: 6).position(a) }
                    if let b = pts.last { Circle().strokeBorder(.white, lineWidth: 2).frame(width: 9, height: 9).position(b) }
                    Image(systemName: "airplane").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(r.heading(at: covered) - 90)).shadow(color: .black, radius: 3).position(here)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 14, y: 4)
            RouteMap(flight: flight, covered: covered).toGo
        }
        .task(id: flight.destination.code) {
            let o = MKMapSnapshotter.Options()
            o.camera = MKMapCamera(lookingAtCenter: r.point(at: 0.5).cl, fromDistance: max(6_000_000, r.lengthKm * 1000 * 5), pitch: 0, heading: 0)
            o.size = CGSize(width: Self.side, height: Self.side)
            o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
            if let s = try? await MKMapSnapshotter(options: o).start() { withAnimation(.easeOut(duration: 0.5)) { shot = s } }
        }
    }
}
