import AppKit
import SwiftUI

/// What a press feels and sounds like, and the cabin chimes. All sound is made here, nothing is downloaded.
@MainActor
enum Feedback {
    private static let tickSound = tone([(2100, 1)], seconds: 0.035, decay: 90, volume: 0.16)
    private static let pressSound = tone([(1250, 1), (2500, 0.3)], seconds: 0.06, decay: 60, volume: 0.22)
    // The two-note cabin chime: a bright note, then a lower one a moment later, each ringing out.
    private static let chimeSound = chord([(0, 784), (0.42, 622)], ring: 1.6, volume: 0.3)
    private static let dingSound = chord([(0, 784)], ring: 1.8, volume: 0.28)

    /// Moving between choices: a card, a plane, a sound.
    static func tick() { haptic(.levelChange); play(tickSound) }
    /// Pressing a button.
    static func press() { haptic(.levelChange); play(pressSound) }
    /// Fasten seat belts.
    static func chime() { haptic(.levelChange); play(chimeSound) }
    /// Arrived.
    static func ding() { play(dingSound) }

    static func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// Each sound has a few ready-made copies taken in turn: nothing is created at the moment of the press, so the
    /// click lands with the haptic instead of a beat after it, and quick repeats overlap instead of cutting off.
    private static var voices: [ObjectIdentifier: (copies: [NSSound], next: Int)] = [:]

    private static func play(_ sound: NSSound?) {
        guard let sound, !AppModel.testing else { return }
        let key = ObjectIdentifier(sound)
        var v = voices[key] ?? ((0..<6).compactMap { _ in sound.copy() as? NSSound }, 0)
        guard !v.copies.isEmpty else { return }
        let one = v.copies[v.next]
        if one.isPlaying { one.stop() }
        one.play()
        v.next = (v.next + 1) % v.copies.count
        voices[key] = v
    }

    /// Call once at launch so the first press is as quick as the rest.
    static func warm() { for s in [tickSound, pressSound, chimeSound, dingSound] { if let s { voices[ObjectIdentifier(s)] = ((0..<6).compactMap { _ in s.copy() as? NSSound }, 0) } } }

    private static func tone(_ partials: [(Double, Double)], seconds: Double, decay: Double, volume: Double) -> NSSound? {
        wav(seconds: seconds) { t in
            partials.reduce(0) { $0 + sin(2 * .pi * $1.0 * t) * $1.1 } * exp(-t * decay) * volume
        }
    }

    private static func chord(_ notes: [(Double, Double)], ring: Double, volume: Double) -> NSSound? {
        wav(seconds: (notes.last?.0 ?? 0) + ring) { t in
            notes.reduce(0) { sum, note in
                let u = t - note.0
                guard u >= 0 else { return sum }
                let attack = min(1, u / 0.006)
                let body = sin(2 * .pi * note.1 * u) + 0.35 * sin(2 * .pi * note.1 * 2 * u) * exp(-u * 6) + 0.12 * sin(2 * .pi * note.1 * 3 * u) * exp(-u * 10)
                return sum + body * attack * exp(-u * 3.2) * volume
            }
        }
    }

    private static func wav(seconds: Double, _ sample: (Double) -> Double) -> NSSound? {
        let rate = 44_100, count = Int(seconds * Double(rate))
        var data = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
        for i in 0..<count {
            let t = Double(i) / Double(rate), fade = min(1, Double(count - i) / 400)
            put(Int16(max(-1, min(1, sample(t) * fade)) * 32_000))
        }
        return NSSound(data: data)
    }
}

/// Every button answers the finger: it sinks a little, springs back, and clicks.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PressBody(configuration: configuration) }
}

/// Lifts a little under the pointer, sinks at once when pressed, springs back on release.
private struct PressBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var over = false

    var body: some View {
        let down = configuration.isPressed
        configuration.label
            .scaleEffect(down ? 0.94 : (over ? 1.03 : 1))
            .brightness(down ? -0.08 : (over ? 0.06 : 0))
            .animation(down ? .easeOut(duration: 0.08) : .spring(response: 0.3, dampingFraction: 0.6), value: down)
            .animation(.easeOut(duration: 0.15), value: over)
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .onChange(of: down) { _, d in if d { Feedback.press() } }
    }
}

extension View {
    /// Liquid Glass on macOS 26 and later, the frosted material before that.
    @ViewBuilder func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            // Liquid Glass, plus the bright rim Control Centre panels have: light catching the top-left edge and
            // a fainter glint bottom-right, so a panel reads as a pane of glass even over dark sea
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .overlay(shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0), .init(color: .white.opacity(0.08), location: 0.35),
                                                             .init(color: .white.opacity(0.04), location: 0.7), .init(color: .white.opacity(0.3), location: 1)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).allowsHitTesting(false))
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}
