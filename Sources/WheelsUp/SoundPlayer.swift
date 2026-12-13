import AVFoundation
import AppKit
import FlightCore
import SwiftUI

/// Plays the flight's sound: generated noise, or the Spotify app already on this Mac.
@MainActor
final class SoundPlayer: ObservableObject {
    @Published var choice: SoundChoice = .off
    @Published var playing = false
    @Published var track = ""           // Spotify: "Song · Artist"
    @Published var artwork: URL?

    private var engine: AVAudioEngine?
    private var poll: Timer?
    private var fade: Timer?

    func start(_ c: SoundChoice) {
        stop()
        choice = c
        switch c {
        case .cabin: noise(.cabin)
        case .rain: noise(.rain)
        case .spotify:
            let uri = Spotify.uri(from: UserDefaults.standard.string(forKey: "playlist") ?? "")
            Spotify.tell(uri.map { "play track \"\($0)\"" } ?? "play")
            playing = true
            refresh()
            poll = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        case .off: break
        }
    }

    func toggle() {
        switch choice {
        case .cabin, .rain:
            playing.toggle()
            ramp(to: playing ? 0.5 : 0)
        case .spotify:
            Spotify.tell("playpause"); playing.toggle()
        case .off: break
        }
    }

    func stop() {
        poll?.invalidate(); poll = nil
        if choice == .spotify, playing { Spotify.tell("pause") }
        if let e = engine {
            ramp(to: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { e.stop() }
        }
        engine = nil
        playing = false; track = ""; artwork = nil; choice = .off
    }

    private func noise(_ kind: NoiseGen.Kind) {
        let e = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        var left = NoiseGen(kind, seed: 0x9E3779B97F4A7C15), right = NoiseGen(kind, seed: 0xD1B54A32D192ED03)
        let source = AVAudioSourceNode { _, _, frames, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            for i in 0..<Int(frames) {
                let l = Float(left.next()), r = Float(right.next())
                buffers[0].mData?.assumingMemoryBound(to: Float.self)[i] = l
                if buffers.count > 1 { buffers[1].mData?.assumingMemoryBound(to: Float.self)[i] = r }
            }
            return noErr
        }
        e.attach(source)
        e.connect(source, to: e.mainMixerNode, format: format)
        e.mainMixerNode.outputVolume = 0
        guard (try? e.start()) != nil else { return }
        engine = e
        playing = true
        ramp(to: 0.5)       // comes up over two seconds, never snaps on
    }

    private func ramp(to target: Float) {
        fade?.invalidate()
        guard let mixer = engine?.mainMixerNode else { return }
        let from = mixer.outputVolume
        var step = 0
        fade = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
            step += 1
            mixer.outputVolume = from + (target - from) * Float(step) / 40
            if step >= 40 { t.invalidate() }
        }
    }

    private func refresh() {
        Task.detached {
            let out = Spotify.ask("if player state is playing then\nreturn (name of current track) & \"\\n\" & (artist of current track) & \"\\n\" & (artwork url of current track)\nelse\nreturn \"\"\nend if")
            let parts = out.split(separator: "\n").map(String.init)
            await MainActor.run {
                guard self.choice == .spotify else { return }
                self.playing = parts.count >= 2
                if parts.count >= 2 { self.track = parts[0] + " · " + parts[1] }
                if parts.count >= 3 { self.artwork = URL(string: parts[2]) }
            }
        }
    }
}

/// Talks to the Spotify desktop app through AppleScript. Nothing goes over the network from here.
enum Spotify {
    static var installed: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil }

    /// Accepts a share link or a spotify: URI for a playlist, album or track.
    static func uri(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("spotify:") { return t.contains("\"") ? nil : t }
        guard let url = URL(string: t), url.host == "open.spotify.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.hasPrefix("intl-") }
        guard parts.count >= 2, ["playlist", "album", "track"].contains(parts[0]), parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return "spotify:\(parts[0]):\(parts[1])"
    }

    @discardableResult
    static func ask(_ body: String) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application \"Spotify\"\n\(body)\nend tell"]
        p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tell(_ command: String) { DispatchQueue.global().async { ask(command) } }
}

/// A record that turns while sound plays. Click it to play or pause; point at it and the other sounds appear beside it.
struct Disc: View {
    @ObservedObject var sound: SoundPlayer
    @State private var open = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Feedback.press()
                // from silence, a click starts the cabin hum
                if sound.choice == .off { sound.start(.cabin) } else { sound.toggle() }
            } label: {
                // turned by the graphics card, not redrawn: a redraw every frame made the whole window stutter
                Spin(turning: sound.playing) {
                    ZStack {
                        Circle().fill(Color(white: 0.07))
                        ForEach(0..<5, id: \.self) { i in
                            Circle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(CGFloat(4 + i * 4))
                        }
                        label.frame(width: 34, height: 34).clipShape(Circle())
                        Circle().fill(Color(white: 0.07)).frame(width: 5, height: 5)
                        // a sliver of light so the turning reads even on a plain label
                        Circle().trim(from: 0.02, to: 0.10).stroke(.white.opacity(0.22), lineWidth: 8).padding(10)
                    }
                    .frame(width: 68, height: 68)
                }
                .frame(width: 68, height: 68)
                .overlay {
                    if !sound.playing { Image(systemName: "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white).shadow(radius: 4) }
                }
                .opacity(sound.playing ? 1 : 0.75)
            }
            .buttonStyle(Press())
            if open {
                HStack(spacing: 6) {
                    pick(.cabin, "airplane"); pick(.rain, "cloud.rain.fill"); pick(.spotify, "music.note"); pick(.off, "speaker.slash.fill")
                }
                .padding(6).glass(in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .leading)))
            } else if sound.choice == .spotify && !sound.track.isEmpty {
                // only a song has a name worth showing
                Text(sound.track).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                    .frame(maxWidth: 260, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeInOut(duration: 0.2)) { open = h } }
        .animation(.easeInOut(duration: 0.3), value: sound.playing)
    }

    func pick(_ c: SoundChoice, _ icon: String) -> some View {
        Button {
            Feedback.press()
            if c == .off { sound.stop() } else if c != sound.choice { sound.start(c) }
        } label: {
            Image(systemName: icon).font(.system(size: 18, weight: .bold))
                .foregroundStyle(sound.choice == c ? .black : .white)
                .frame(width: 44, height: 44)
                .background(sound.choice == c ? Color.white : Color.clear, in: Circle())
        }
        .buttonStyle(Press()).help(c.rawValue)
    }

    @ViewBuilder var label: some View {
        if let url = sound.artwork {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(white: 0.3) }
        } else {
            switch sound.choice {
            case .rain: LinearGradient(colors: [Color(red: 0.35, green: 0.5, blue: 0.62), Color(red: 0.16, green: 0.24, blue: 0.36)], startPoint: .top, endPoint: .bottom)
            case .spotify: Color(red: 0.11, green: 0.73, blue: 0.33)
            default: LinearGradient(colors: [Color(red: 0.85, green: 0.62, blue: 0.3), Color(red: 0.5, green: 0.3, blue: 0.16)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

/// Turns its content once every six seconds. The turning is a layer animation, so it costs the app nothing per frame.
struct Spin<Content: View>: NSViewRepresentable {
    var turning: Bool
    @ViewBuilder var content: Content

    func makeNSView(context: Context) -> Box {
        let box = Box()
        let host = NSHostingView(rootView: content)
        host.wantsLayer = true
        box.addSubview(host)
        return box
    }

    func updateNSView(_ box: Box, context: Context) {
        (box.subviews.first as? NSHostingView<Content>)?.rootView = content
        box.turning = turning
        box.needsLayout = true
    }

    final class Box: NSView {
        var turning = false
        override func layout() {
            super.layout()
            guard let host = subviews.first, let layer = host.layer else { return }
            host.frame = bounds
            // AppKit puts a view's layer anchor in its corner; a record turns about its middle
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            if layer.animation(forKey: "spin") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0; spin.toValue = -2 * Double.pi; spin.duration = 6; spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                layer.add(spin, forKey: "spin")
            }
            // stop where it is, and carry on from there
            if turning, layer.speed == 0 {
                let held = layer.timeOffset
                layer.speed = 1; layer.timeOffset = 0; layer.beginTime = 0
                layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - held
            } else if !turning, layer.speed != 0 {
                layer.timeOffset = layer.convertTime(CACurrentMediaTime(), from: nil)
                layer.speed = 0
            }
        }
    }
}
