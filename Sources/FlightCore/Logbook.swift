import Foundation

/// One flight that was flown to the end (or landed early), as kept in the logbook.
public struct LoggedFlight: Equatable, Sendable {
    public var from: String
    public var to: String
    public var minutes: Int
    public init(from: String, to: String, minutes: Int) { self.from = from; self.to = to; self.minutes = minutes }
}

/// What the logbook adds up to.
public struct LogbookTotals: Equatable, Sendable {
    public var flights = 0
    public var km = 0.0
    public var minutes = 0
    public var airports = 0
    /// The pairs of airports flown between, each once, for drawing on a globe.
    public var legs: [(from: Airport, to: Airport)] = []
    public init() {}

    public static func == (a: LogbookTotals, b: LogbookTotals) -> Bool {
        a.flights == b.flights && a.km == b.km && a.minutes == b.minutes && a.airports == b.airports && a.legs.count == b.legs.count
    }
}

public enum Logbook {
    /// Flights between airports the app does not know are counted for their time but add no distance.
    public static func totals(_ flights: [LoggedFlight]) -> LogbookTotals {
        var t = LogbookTotals(), seen = Set<String>(), drawn = Set<String>()
        for f in flights {
            t.flights += 1
            t.minutes += max(0, f.minutes)
            guard let a = Airports.byCode[f.from], let b = Airports.byCode[f.to] else { continue }
            t.km += Geo.distanceKm(a.coordinate, b.coordinate)
            seen.insert(a.code); seen.insert(b.code)
            let key = [a.code, b.code].sorted().joined(separator: "-")
            if drawn.insert(key).inserted { t.legs.append((a, b)) }
        }
        t.airports = seen.count
        return t
    }

    /// 38 degrees to the side while the wheels are on the ground, easing to straight behind as the plane climbs away.
    /// `lift` is 0 on the runway and 1 once the plane is well clear of it.
    public static func sideView(lift: Double) -> Double {
        let x = max(0, min(1, lift))
        return 38 * (1 - x * x * (3 - 2 * x))
    }
}
