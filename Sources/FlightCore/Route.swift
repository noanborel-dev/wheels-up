import Foundation

/// The path actually flown: down the departure runway, a gentle turn onto course,
/// the great circle, a turn onto final, and a stop at the far end of the arrival runway.
public struct Route: Sendable {
    public let points: [Coordinate]
    let along: [Double]             // km from the start to each point
    public var lengthKm: Double { along.last ?? 0 }

    static let step = 0.5           // km between points

    public init(from origin: Airport, to dest: Airport) {
        let far = Geo.distanceKm(origin.coordinate, dest.coordinate)
        let course = Geo.bearing(from: origin.coordinate, to: dest.coordinate)
        let back = Geo.bearing(from: dest.coordinate, to: origin.coordinate)
        let dep = Route.runway(of: origin, toward: course)
        // The arrival runway is flown the other way: touch down at its far end, stop at its start.
        let arr = Route.runway(of: dest, toward: back)
        let inbound = (arr.heading + 180).truncatingRemainder(dividingBy: 360)
        let threshold = Geo.destination(from: arr.start, bearing: arr.heading, km: arr.length)

        // Short hops turn tighter and line up closer in, like a small plane in the circuit; long ones sweep wide.
        let maxRate = max(5, min(12, 600 / max(far, 1)))        // degrees of heading per km at full bank
        let radius = 57.3 / maxRate
        let straightOut = min(6, far * 0.08)
        let finalKm = max(3 * radius, min(12, far * 0.2))       // how far out the plane is lined up with the runway
        let look = 0.8 * radius
        let easePerKm = maxRate / max(1.5, radius * 0.6) // the turn builds and unwinds over a stretch, never at once

        var p = dep.start, h = dep.heading, rate = 0.0, gone = 0.0
        var pts = [p]
        var landed = false, onFinal = false
        let fix = Geo.destination(from: threshold, bearing: inbound + 180, km: finalKm)
        var toGo = far
        for _ in 0..<Int(far * 4 + 400) * 10 {
            // fine steps wherever the path bends, so the curve is a curve; long strides on the straight
            let st = (abs(rate) > 0.02 || gone < dep.length + straightOut + 2 || toGo < finalKm * 2 + 30) ? 0.1 : 1.0
            let ease = easePerKm * st
            p = Geo.destination(from: p, bearing: h, km: st)
            gone += st
            pts.append(p)
            toGo = Geo.distanceKm(p, threshold)
            if gone > dep.length + straightOut {
                // how far out along the extended centreline the plane is; aim a little further in, never beyond the final fix
                let off = Route.turn(from: (inbound + 180).truncatingRemainder(dividingBy: 360), to: Geo.bearing(from: threshold, to: p))
                let out = toGo * cos(off * .pi / 180)
                // first to the final fix, wherever the plane is coming from; only then down the centreline
                if !onFinal, Geo.distanceKm(p, fix) < 1.1 * radius { onFinal = true }
                if onFinal, out < st { landed = true; break }
                let aim = onFinal ? Geo.destination(from: threshold, bearing: inbound + 180, km: min(finalKm, out - look)) : fix
                let want = Route.turn(from: h, to: Geo.bearing(from: p, to: aim))
                let target = max(-maxRate, min(maxRate, want / max(1, radius * 0.5)))
                rate += max(-ease, min(ease, target - rate))
                h += rate * st
            }
        }
        if !landed { pts.append(threshold); p = threshold; h = inbound }
        // touch down and roll out to a stop, easing the last few metres of drift onto the centreline
        let n = max(2, Int(arr.length / 0.1))
        for i in 1...n {
            let t = Double(i) / Double(n), d = arr.length * t, blend = t * t * (3 - 2 * t)
            pts.append(Geo.point(from: Geo.destination(from: p, bearing: h, km: d), to: Geo.destination(from: threshold, bearing: inbound, km: d), fraction: blend))
        }
        points = pts
        var d = [0.0]
        for i in 1..<pts.count { d.append(d[i - 1] + Geo.distanceKm(pts[i - 1], pts[i])) }
        along = d
    }

    /// Runway start and heading for leaving toward `bearing`. Arrivals pass the opposite course and reverse the result.
    static func runway(of a: Airport, toward bearing: Double) -> (start: Coordinate, heading: Double, length: Double) {
        guard a.runway.count == 2 else { return (a.coordinate, bearing, 2.5) }
        let h = Geo.bearing(from: a.runway[0], to: a.runway[1]), len = Geo.distanceKm(a.runway[0], a.runway[1])
        return turn(from: h, to: bearing).magnitude <= 90 ? (a.runway[0], h, len) : (a.runway[1], (h + 180).truncatingRemainder(dividingBy: 360), len)
    }

    /// Signed smallest turn in degrees, right positive.
    public static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Where the plane is after flying fraction `f` (0...1) of the route's length.
    public func point(at f: Double) -> Coordinate {
        let (i, t) = locate(f)
        return Geo.point(from: points[i], to: points[i + 1], fraction: t)
    }

    /// Which way the nose points there. Measured across a short stretch around the plane,
    /// so it swings continuously through a turn instead of stepping from one segment to the next.
    public func heading(at f: Double) -> Double {
        let d = max(0, min(1, f)) * lengthKm, reach = min(1.2, lengthKm / 4)
        let a = max(0, min(lengthKm - 2 * reach, d - reach))
        return Geo.bearing(from: point(at: a / lengthKm), to: point(at: (a + 2 * reach) / lengthKm))
    }

    func locate(_ f: Double) -> (Int, Double) {
        let d = max(0, min(1, f)) * lengthKm
        var lo = 0, hi = along.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if along[m] <= d { lo = m } else { hi = m } }
        let span = along[lo + 1] - along[lo]
        return (lo, span > 0 ? (d - along[lo]) / span : 0)
    }
}

extension FlightProfile {
    /// Share of cruise speed at each moment: rolling slowly at both ends.
    /// Accelerates down the runway to liftoff speed (about a third of cruise), then on up to cruise.
    func pace(at p: Double) -> Double {
        let e = edge(at: p), r = roll
        // one steady push from standstill to liftoff speed, and the same push carries on into the climb, tapering toward cruise
        if e < r { return 0.31 * (e / r) }
        let t = (e - r) / (1 - r)
        // The push of the roll eases off over the first seconds in the air instead of stopping dead,
        // then speed builds gently all the way up the climb, in step with height.
        let share = 0.2, fade = share * 0.69 * r / (0.31 * (1 - r))
        return 0.31 + 0.69 * (share * (1 - exp(-t / fade)) + (1 - share) * t * t)
    }

    /// Fraction of the route covered when fraction `p` of the time has passed.
    public func covered(at p: Double) -> Double {
        let n = 4000, upTo = max(0, min(1, p))
        var done = 0.0, all = 0.0
        for i in 0..<n {
            let a = Double(i) / Double(n), v = pace(at: a + 0.5 / Double(n))
            all += v
            if a + 1 / Double(n) <= upTo { done += v } else if a < upTo { done += v * (upTo - a) * Double(n) }
        }
        return done / all
    }
}

extension FlightProfile {
    /// 0...1 through the climb (or back through the descent), 1 at cruise.
    func edge(at p: Double) -> Double { max(0, min(1, min(p, 1 - p) / climbShare)) }

    static func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

    /// True while the wheels are on the runway.
    public func onGround(at p: Double) -> Bool { edge(at: p) < roll }

    /// 0...1: the moment after liftoff when the plane pulls ahead of a chase camera before it catches up.
    public func surge(at p: Double) -> Double {
        guard p < 0.5 else { return 0 }
        let e = edge(at: p), r = roll
        return FlightProfile.ramp(e, r * 0.95, r + secs(8)) * (1 - FlightProfile.ramp(e, r + secs(20), r + secs(50)))
    }

    /// How far the plane has left the ground, 0...1. Zero during the roll, then quick at first,
    /// which is what makes the shadow peel away right after liftoff.
    public func air(at p: Double) -> Double {
        let a = max(0, (edge(at: p) - roll) / (1 - roll))
        return pow(a, 0.6)
    }

    /// Nose attitude in degrees. Takeoff follows airline practice: rotate at about 3 degrees a second to 15,
    /// hold through the initial climb, ease level by cruise. Arriving: slightly nose-down, a flare at touchdown, nose lowered on the roll-out.
    public func noseUp(at p: Double) -> Double {
        let e = edge(at: p), r = roll, ramp = FlightProfile.ramp
        if p < 0.5 { return 12 * ramp(e, r * 0.95, r * 0.95 + secs(6)) * (1 - ramp(e, 0.25, 1)) }
        return -3 * ramp(e, 0.3, 0.5) * (1 - ramp(e, 0.6, 1)) + 7 * (1 - ramp(e, r, r + secs(15))) * ramp(e, r - secs(3), r)   // flare, then the nose comes down as the wheels settle
    }
}
