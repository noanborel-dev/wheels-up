import Foundation

/// What plays during a flight.
public enum SoundChoice: String, CaseIterable, Sendable, Identifiable {
    case cabin = "Cabin hum"      // steady low rumble: analytic, heads-down work
    case rain = "Rain"            // softer and more varied: writing, design, ideas
    case spotify = "Spotify"
    case off = "Silence"
    public var id: String { rawValue }

    /// A first guess from the task's own words; the picker can override it.
    public static func guess(for title: String) -> SoundChoice {
        let t = title.lowercased()
        let creative = ["write", "writing", "draft", "design", "idea", "brainstorm", "sketch", "name", "story", "copy", "pitch", "concept"]
        return creative.contains { t.contains($0) } ? .rain : .cabin
    }
}

/// Endless noise, made sample by sample so there is no file and no loop point.
public struct NoiseGen: Sendable {
    public enum Kind: Sendable { case cabin, rain }
    let kind: Kind
    var seed: UInt64
    var brown = 0.0, slow = 0.0
    var b = [Double](repeating: 0, count: 7)
    var n = 0.0

    public init(_ kind: Kind, seed: UInt64 = 0x9E3779B97F4A7C15) { self.kind = kind; self.seed = seed }

    mutating func white() -> Double {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Double(seed >> 11) / Double(1 << 53) * 2 - 1
    }

    /// Next sample in -1...1 at 44.1 kHz.
    public mutating func next() -> Double {
        let w = white()
        n += 1
        switch kind {
        case .cabin:
            // brown noise (a leaky running sum) with a very slow swell, like air over a fuselage
            brown = (brown + 0.02 * w) / 1.02
            slow += 0.00002 * (white() - slow)
            return max(-1, min(1, brown * 3.2 * (0.9 + slow * 40)))
        case .rain:
            // pink noise (Kellet's filter): energy falls off gently toward the highs
            b[0] = 0.99886 * b[0] + w * 0.0555179; b[1] = 0.99332 * b[1] + w * 0.0750759
            b[2] = 0.96900 * b[2] + w * 0.1538520; b[3] = 0.86650 * b[3] + w * 0.3104856
            b[4] = 0.55000 * b[4] + w * 0.5329522; b[5] = -0.7616 * b[5] - w * 0.0168980
            let pink = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362
            b[6] = w * 0.115926
            let gust = 0.8 + 0.2 * sin(n / 44100 * 2 * .pi / 11)
            return max(-1, min(1, pink * 0.09 * gust))
        }
    }
}
