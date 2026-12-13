import Foundation

/// An aircraft you can fly. Its cruise speed decides how far a block of time takes you.
public struct Airframe: Equatable, Sendable, Identifiable {
    public let id: String          // also the model's file name
    public let name: String
    public let cruiseKmh: Double
    public let cruiseAltM: Double
    /// How large it is drawn next to the others (an airliner is 1).
    public let size: Double
    /// Its longest real dimension in metres (length or wingspan), for drawing it to scale against the runway.
    public let metres: Double

    /// Published cruise figures, rounded.
    public static let all: [Airframe] = [
        Airframe(id: "concorde", name: "Concorde", cruiseKmh: 2150, cruiseAltM: 18300, size: 1, metres: 61.7),
        Airframe(id: "b787", name: "Boeing 787-9", cruiseKmh: 900, cruiseAltM: 12200, size: 1, metres: 63),
        // Flagship business jet: the fastest in service (Mach 0.92 cruise). The model is the shorter Global 5000 airframe.
        Airframe(id: "global", name: "Global 8000", cruiseKmh: 980, cruiseAltM: 14300, size: 0.85, metres: 33.8),
        Airframe(id: "g550", name: "Gulfstream G550", cruiseKmh: 850, cruiseAltM: 12500, size: 0.78, metres: 29.4),
        Airframe(id: "pc12", name: "Pilatus PC-12", cruiseKmh: 530, cruiseAltM: 9100, size: 0.6, metres: 16.3),
    ]
    public static func named(_ id: String) -> Airframe { all.first { $0.id == id } ?? all[1] }

    /// How far it gets in a block, in km.
    public func rangeKm(minutes: Double) -> Double { cruiseKmh * minutes / 60 }
}
