import Foundation

public struct Coordinate: Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

public enum Geo {
    static let earthKm = 6371.0
    static func rad(_ d: Double) -> Double { d * .pi / 180 }
    static func deg(_ r: Double) -> Double { r * 180 / .pi }

    static func angle(_ a: Coordinate, _ b: Coordinate) -> Double {
        let dLat = rad(b.lat - a.lat), dLon = rad(b.lon - a.lon)
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(rad(a.lat)) * cos(rad(b.lat)) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * atan2(sqrt(h), sqrt(1 - h))
    }

    public static func distanceKm(_ a: Coordinate, _ b: Coordinate) -> Double { angle(a, b) * earthKm }

    /// Point along the great circle, fraction 0...1.
    public static func point(from a: Coordinate, to b: Coordinate, fraction f: Double) -> Coordinate {
        let d = angle(a, b)
        guard d > 1e-9 else { return a }
        let x = sin((1 - f) * d) / sin(d), y = sin(f * d) / sin(d)
        let la1 = rad(a.lat), lo1 = rad(a.lon), la2 = rad(b.lat), lo2 = rad(b.lon)
        let px = x * cos(la1) * cos(lo1) + y * cos(la2) * cos(lo2)
        let py = x * cos(la1) * sin(lo1) + y * cos(la2) * sin(lo2)
        let pz = x * sin(la1) + y * sin(la2)
        return Coordinate(lat: deg(atan2(pz, sqrt(px * px + py * py))), lon: deg(atan2(py, px)))
    }

    /// Compass heading in degrees, 0 = north.
    public static func bearing(from a: Coordinate, to b: Coordinate) -> Double {
        let la1 = rad(a.lat), la2 = rad(b.lat), dLon = rad(b.lon - a.lon)
        let y = sin(dLon) * cos(la2)
        let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dLon)
        return (deg(atan2(y, x)) + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The point `km` away from `a` along a compass bearing.
    public static func destination(from a: Coordinate, bearing: Double, km: Double) -> Coordinate {
        let d = km / earthKm, b = rad(bearing), la1 = rad(a.lat), lo1 = rad(a.lon)
        let la2 = asin(sin(la1) * cos(d) + cos(la1) * sin(d) * cos(b))
        let lo2 = lo1 + atan2(sin(b) * sin(d) * cos(la1), cos(d) - sin(la1) * sin(la2))
        return Coordinate(lat: deg(la2), lon: (deg(lo2) + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
}
