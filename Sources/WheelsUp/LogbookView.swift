import FlightCore
import MapKit
import SwiftUI

extension Log {
    /// Every flight ever landed, oldest first.
    static func flights() -> [LoggedFlight] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let from = row["from"] as? String, let to = row["to"] as? String else { return nil }
            return LoggedFlight(from: from, to: to, minutes: row["minutes"] as? Int ?? 0)
        }
    }
}

private func hours(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min" }
private func km(_ value: Double) -> String { Int(value.rounded()).formatted(.number.grouping(.automatic)) + " km" }

/// How far you have flown, in the corner of the idle screen. Hover for the short version, click for the globe.
struct LogbookPill: View {
    var totals: LogbookTotals
    var open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .trailing, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "globe.europe.africa.fill").font(.system(size: 17, weight: .semibold))
                    Text(km(totals.km)).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("flown").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                if hover {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(totals.flights) flight\(totals.flights == 1 ? "" : "s") · \(totals.airports) airports")
                        Text("\(hours(totals.minutes)) in focus")
                    }
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                    .transition(.opacity)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        }
        .buttonStyle(Press())
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
        .help("Your logbook")
    }
}

/// The logbook: every route you have flown drawn on the Earth, and what it adds up to.
struct LogbookView: View {
    var totals: LogbookTotals
    var close: () -> Void
    @State private var shot: MKMapSnapshotter.Snapshot?
    static let side = 520.0

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.05, blue: 0.09).opacity(0.96).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 34) {
                ZStack {
                    Circle().fill(Color(red: 0.05, green: 0.09, blue: 0.17))
                    if let shot {
                        Image(nsImage: shot.image).resizable().clipShape(Circle())      // only the Earth is cut round: the hops rise past its edge
                        // Where a place sits on the picture of the globe, and how high above the ground (0 = on it, in Earth
                        // radii). Worked out here on a sphere: the map's own answer is only right near the middle of the picture.
                        let look = fit(shot)
                        ForEach(Array(totals.legs.enumerated()), id: \.offset) { _, leg in
                            // Each flight is a hop: its track along the ground stays as a faint shadow, and the line itself
                            // leaves the globe and comes back down. Longer flights climb higher.
                            let (flat, pts) = Self.hop(leg.from.coordinate, leg.to.coordinate, look)
                            Path { p in p.addLines(flat) }.stroke(.black.opacity(0.4), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                            Path { p in p.addLines(pts) }
                                .stroke(LinearGradient(colors: [Color(red: 1, green: 0.82, blue: 0.5), .white, Color(red: 0.6, green: 0.85, blue: 1)], startPoint: .leading, endPoint: .trailing),
                                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                .shadow(color: .white.opacity(0.7), radius: 5)
                            ForEach([leg.from, leg.to], id: \.code) { a in
                                if look.inSight(a.coordinate) {
                                    Circle().fill(.white).frame(width: 7, height: 7).shadow(color: .white, radius: 4).position(look.spot(a.coordinate, up: 0))
                                }
                            }
                        }
                    }
                }
                .frame(width: Self.side, height: Self.side)
                .background(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                .shadow(color: Color(red: 0.3, green: 0.55, blue: 1).opacity(0.25), radius: 60)

                HStack(spacing: 56) {
                    figure(km(totals.km), "flown")
                    figure(hours(totals.minutes), "in focus")
                    figure("\(totals.flights)", totals.flights == 1 ? "flight" : "flights")
                    figure("\(totals.airports)", "airports")
                }
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(.white).frame(width: 44, height: 44).glass(in: Circle(), interactive: true)
            }
            .buttonStyle(Press()).keyboardShortcut(.cancelAction)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 28).padding(.top, 40)
        }
        .task {
            let o = MKMapSnapshotter.Options()
            o.camera = MKMapCamera(lookingAtCenter: centre.cl, fromDistance: Self.heightKm * 1000, pitch: 0, heading: 0)
            o.size = CGSize(width: Self.side, height: Self.side)
            o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
            if let s = try? await MKMapSnapshotter(options: o).start() { withAnimation(.easeOut(duration: 0.5)) { shot = s } }
        }
    }

    static let heightKm = 13_000.0

    /// The middle of everywhere you have been, found on the sphere (an average of latitudes and longitudes goes wrong
    /// across oceans).
    var centre: Coordinate {
        let all = totals.legs.flatMap { [$0.from.coordinate, $0.to.coordinate] }
        guard !all.isEmpty else { return Coordinate(lat: 40.4, lon: -3.7) }
        var x = 0.0, y = 0.0, z = 0.0
        for c in all { let la = c.lat * .pi / 180, lo = c.lon * .pi / 180; x += cos(la) * cos(lo); y += cos(la) * sin(lo); z += sin(la) }
        return Coordinate(lat: atan2(z, (x * x + y * y).squareRoot()) * 180 / .pi, lon: atan2(y, x) * 180 / .pi)
    }

    /// The camera that really took the picture. The map does not say how far back it stood (it stops short of what is asked
    /// for), so that is worked out from two things measured on the picture: how big 300 km looks at the middle, where the
    /// map's own answer is exact, and how wide the globe's disc is.
    func fit(_ shot: MKMapSnapshotter.Snapshot) -> Globe3 {
        let r = 6_371.0
        let north = Geo.destination(from: centre, bearing: 0, km: 300)
        let perKm = abs(Double(shot.point(for: centre.cl).y - shot.point(for: north.cl).y)) / 300
        let disc = Self.discRadius(shot.image) ?? Self.side * 0.47
        let g = perKm * r
        let height = g > disc ? 2 * r * disc * disc / (g * g - disc * disc) : Self.heightKm
        return Globe3(centre: centre, heightKm: height, scale: perKm * height)
    }

    /// How many points from the middle of the picture the edge of the Earth is: the farthest of the four directions in
    /// which something brighter than space is first met.
    static func discRadius(_ image: NSImage) -> Double? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, h = rep.pixelsHigh, per = Double(w) / side
        func lit(_ x: Int, _ y: Int) -> Bool {
            var sum = 0.0
            for dx in -2...2 { for dy in -2...2 {
                guard let c = rep.colorAt(x: min(max(x + dx, 0), w - 1), y: min(max(y + dy, 0), h - 1))?.usingColorSpace(.deviceRGB) else { continue }
                sum += Double(c.redComponent + c.greenComponent + c.blueComponent) / 3
            } }
            return sum / 25 > 0.07
        }
        var best = 0.0
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            // walk in from the edge of the picture toward the middle
            for step in stride(from: w / 2 - 3, to: 0, by: -1) where lit(w / 2 + dx * step, h / 2 + dy * step) { best = max(best, Double(step) / per); break }
        }
        return best > side * 0.2 ? best : nil
    }

    /// The track along the ground, and one clean bow between the two airports that bulges away from the middle of the globe.
    static func hop(_ from: Coordinate, _ to: Coordinate, _ look: Globe3) -> (flat: [CGPoint], bow: [CGPoint]) {
        let steps = 56
        let ground: [Coordinate] = (0...steps).map { Geo.point(from: from, to: to, fraction: Double($0) / Double(steps)) }
        let flat: [CGPoint] = ground.filter { look.inSight($0) }.map { look.spot($0, up: 0) }
        let a = look.spot(from, up: 0), b = look.spot(to, up: 0)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let span = max(hypot(b.x - a.x, b.y - a.y), 1)
        var out = CGPoint(x: -(b.y - a.y) / span, y: (b.x - a.x) / span)
        // a hop goes up the screen; a flight that itself runs straight up the screen bows away from the middle instead
        let up: Bool = abs(out.y) > 0.25 ? out.y < 0 : out.x * (mid.x - side / 2) > 0
        if !up { out = CGPoint(x: -out.x, y: -out.y) }
        let lift = span * 0.55
        let peak = CGPoint(x: mid.x + out.x * lift, y: mid.y + out.y * lift)
        let bow: [CGPoint] = (0...steps).map { i in
            let t: CGFloat = CGFloat(i) / CGFloat(steps)
            let u: CGFloat = 1 - t
            let wa: CGFloat = u * u, wp: CGFloat = 2 * u * t, wb: CGFloat = t * t
            let x: CGFloat = wa * a.x + wp * peak.x + wb * b.x
            let y: CGFloat = wa * a.y + wp * peak.y + wb * b.y
            return CGPoint(x: x, y: y)
        }
        return (flat, bow)
    }

    func figure(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
            Text(label).font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.6))
        }
    }
}

/// The Earth as a camera straight above `centre` sees it, north up.
struct Globe3 {
    var centre: Coordinate
    var heightKm: Double
    var scale: Double
    let r = 6_371.0

    private func angle(_ c: Coordinate) -> (away: Double, bearing: Double) {
        (Geo.distanceKm(centre, c) / r, Geo.bearing(from: centre, to: c) * .pi / 180)
    }

    /// On the side of the globe facing the camera.
    func inSight(_ c: Coordinate) -> Bool { cos(angle(c).away) > r / (r + heightKm) + 0.02 }

    /// `up` is the height above the ground in Earth radii.
    func spot(_ c: Coordinate, up: Double) -> CGPoint {
        let (away, bearing) = angle(c), out = r * (1 + up)
        let east = out * sin(away) * sin(bearing), north = out * sin(away) * cos(bearing), toward = out * cos(away)
        let k = scale / (r + heightKm - toward)
        return CGPoint(x: LogbookView.side / 2 + east * k, y: LogbookView.side / 2 - north * k)
    }
}
