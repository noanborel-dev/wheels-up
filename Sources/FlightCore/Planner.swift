import Foundation

public enum Planner {
    /// How far either side of the ring a place may be and still fit the block: 15% of the time, or five minutes on a
    /// short block (never more than half). The flight still lasts exactly the block; the plane flies a touch faster or slower.
    public static func slack(minutes: Double) -> Double { min(0.5, max(0.15, 5 / max(minutes, 1))) }

    /// Places that fit the block. Every airport whose flight time is within the slack of the block is offered, major
    /// airports and the closest fits first; nearer places only fill in when fewer than `limit` fit.
    public static func destinations(from origin: Airport, minutes: Double, plane: Airframe = Airframe.all[1], limit: Int) -> [Airport] {
        let reach = plane.rangeKm(minutes: minutes), band = reach * slack(minutes: minutes)
        let others = Airports.all.filter { $0.code != origin.code }.map { ($0, Geo.distanceKm(origin.coordinate, $0.coordinate)) }
        let inside = others.filter { $0.1 <= reach + band }
        guard !inside.isEmpty else { return others.min { $0.1 < $1.1 }.map { [$0.0] } ?? [] }
        func order(_ a: (Airport, Double), _ b: (Airport, Double)) -> Bool { (a.0.big ? 0 : 1, abs(reach - a.1)) < (b.0.big ? 0 : 1, abs(reach - b.1)) }
        let fits = inside.filter { $0.1 >= reach - band }.sorted(by: order)
        let nearer = inside.filter { $0.1 < reach - band }.sorted(by: order)
        return (fits + nearer.prefix(max(0, limit - fits.count))).map { $0.0 }
    }

    /// The best-fitting place not flown to recently, for blocks that board by themselves.
    public static func destination(from origin: Airport, minutes: Double, plane: Airframe = Airframe.all[1], avoiding recent: [String]) -> Airport {
        let all = destinations(from: origin, minutes: minutes, plane: plane, limit: 40)
        return all.first { !recent.contains($0.code) } ?? all[0]
    }
}

public enum FlightPhase: Equatable, Sendable { case climb, cruise, descent }

/// How the camera rises and falls over a flight. Progress runs 0...1.
public struct FlightProfile: Sendable {
    public let distanceKm: Double
    public let durationSeconds: Double
    public let plane: Airframe
    public let ground = 150.0      // as close as the map allows

    public init(distanceKm: Double, durationSeconds: Double, plane: Airframe = Airframe.all[1]) {
        self.distanceKm = distanceKm
        self.durationSeconds = durationSeconds
        self.plane = plane
    }

    /// Share of the flight spent climbing (and again descending): up to seven minutes, never more than 22% of the block.
    public var climbShare: Double { min(0.22, 420 / max(durationSeconds, 1)) }
    var climbSeconds: Double { climbShare * durationSeconds }
    /// Share of the climb spent with the wheels on the runway: about 16 seconds.
    var roll: Double { min(0.3, 16 / max(climbSeconds, 1)) }
    /// A number of seconds, as a share of the climb.
    func secs(_ s: Double) -> Double { s / max(climbSeconds, 1) }
    /// The camera rides a little above the plane's real cruising height, so the ground keeps sliding by.
    public var cruiseDistance: Double { 2.4 * plane.cruiseAltM }

    /// Height above the ground, tied to the camera so the number always matches what you see. Zero while rolling.
    public func altitudeM(at p: Double) -> Double {
        guard !onGround(at: p) else { return 0 }
        // A real climb: gentle for the first seconds off the runway, strongest in the first third,
        // then tapering all the way to cruising height. Never slow first and fast later.
        let e = edge(at: p), r = roll
        let t = max(0, min(1, (e - r) / (1 - r)))
        let settle = 0.25 + 0.75 * FlightProfile.ramp(e, r, min(r + secs(120), r + (1 - r) * 0.4))
        return plane.cruiseAltM * (1 - (1 - t) * (1 - t)) * settle
    }

    /// How much of the window's height the plane should fill to be in true scale with the map below it.
    public func planeShare(at p: Double) -> Double { plane.metres / (0.40 * cameraDistance(at: p)) }

    /// Height above the ground measured in plane-lengths: what decides how far the shadow sits from the plane.
    public func heightInLengths(at p: Double) -> Double { altitudeM(at: p) / plane.metres }

    /// Ground speed over the map: slow on the runway, fastest at cruise, averaging distance over time.
    public func speedKmh(at p: Double) -> Double {
        let mean = (0..<200).map { pace(at: (Double($0) + 0.5) / 200) }.reduce(0, +) / 200
        return distanceKm / max(durationSeconds / 3600, 0.001) * pace(at: p) / mean
    }

    public func phase(at p: Double) -> FlightPhase {
        if p < climbShare { return .climb }
        if p > 1 - climbShare { return .descent }
        return .cruise
    }

    /// 0 until the wheels leave the runway, then easing up to 1 at cruise (and back down the same way).
    func lift(at p: Double) -> Double {
        let t = max(0, min(1, (edge(at: p) - roll) / (1 - roll)))
        return t * t * (3 - 2 * t)
    }

    /// 0 on the runway, 1 at cruising height.
    public func lift01(at p: Double) -> Double { lift(at: p) }

    /// Metres from camera to the plane. Exponential so the first seconds stay close to the runway.
    public func cameraDistance(at p: Double) -> Double {
        // Fixed during the roll. After liftoff the view draws back at a steady rate, never in a lurch,
        // from the close runway view to the wider one that follows the plane for the rest of the climb.
        let e = edge(at: p), r = roll
        // A close view of fast-moving ground asks the map for more than it can load, and it goes blank, so the
        // view opens steadily to about two kilometres over the first two minutes in the air.
        // It opens from the first moment of the roll at one gentle, even pace, so the ground ahead is always
        // loaded by the time the plane is fast, and eases out as it nears the wide view.
        let lag = secs(1.5), moving = e - lag * (1 - exp(-e / lag))
        let x = max(0, min(1, moving / secs(99))), open = 1.5 * x - 0.5 * x * x * x
        let back = pow(13, open * (1 - lift(at: p)))
        let base = ground * pow(cruiseDistance / ground, lift(at: p)) * back
        // The faster the plane, the more ground the view must hold, or the map cannot load it in time and goes blank:
        // once airborne the view always shows at least five seconds of travel.
        let keep = speedKmh(at: p) / 3.6 * 5 * FlightProfile.ramp(e, r, r + secs(100)) * (1 - lift(at: p))
        // And the ground has to look as far away as the height says: a kilometre up, the view is from well over a kilometre.
        let l = lift(at: p), high = 1.6 * altitudeM(at: p) * (1 - l * l * l * l)
        return (base * base + keep * keep + high * high).squareRoot()
    }

    /// Tilted near the ground, easing toward a shallower look-down at cruise.
    /// On the runway the camera sits lower behind the plane, like a chase view, and lifts as the plane does.
    /// The map will not look flatter than 69 degrees, so that is the runway view, and the plane is drawn from the same angle.
    /// It holds through the roll and the first half minute of the climb, then eases toward the steeper look-down of cruise.
    public func pitch(at p: Double) -> Double {
        // Tilted back on the runway and through the climb, so you look ahead along the route, with no swing at
        // liftoff: only a slow drift toward a view from above as the plane nears cruising height.
        return 56 - 26 * lift(at: p)
    }
}

public struct CalendarBlock: Equatable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var guests: Int
    public init(title: String, start: Date, end: Date, allDay: Bool, guests: Int) {
        self.title = title; self.start = start; self.end = end; self.allDay = allDay; self.guests = guests
    }

    public var minutes: Double { end.timeIntervalSince(start) / 60 }

    /// Time you booked for yourself: nobody else invited, or the title says focus.
    public var isFocusBlock: Bool {
        guard !allDay, minutes >= 20, minutes <= 300 else { return false }
        let t = title.lowercased()
        let marked = ["focus", "deep work", "flight"].contains { t.contains($0) }
        return marked || guests == 0
    }
}
