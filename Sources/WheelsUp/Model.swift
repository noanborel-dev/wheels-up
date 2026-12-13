import AppKit
import EventKit
import FlightCore
import SwiftUI

struct Flight: Equatable {
    var title: String
    var origin: Airport
    var destination: Airport
    var start: Date
    var end: Date
    var tint: Color
    var seat: String
    var sound: SoundChoice = .cabin
    var plane: Airframe = Airframe.all[1]

    var seconds: Double { end.timeIntervalSince(start) }
    var km: Double { Geo.distanceKm(origin.coordinate, destination.coordinate) }
    var profile: FlightProfile { FlightProfile(distanceKm: km, durationSeconds: seconds, plane: plane) }
    var route: Route { Routes.between(origin, destination) }
    /// Where along the route the plane is: fraction of distance, not of time.
/// Where a chase camera points and how far the plane has swung ahead of it. The camera follows the plane's
    /// heading a moment late, as a chase view does, so in a turn you see the nose lead and the frame catch up.
    func chase(at date: Date) -> (heading: Double, yaw: Double) {
        let p = progress(at: date), late = max(0, p - 1.6 / max(seconds, 1))
        let nose = route.heading(at: profile.covered(at: p)), cam = route.heading(at: profile.covered(at: late))
        // On the runway the camera stands off to one side, so you watch the plane lift off, then swings in behind it.
        let side = Logbook.sideView(lift: profile.lift01(at: p))
        return ((cam - side + 360).truncatingRemainder(dividingBy: 360), Route.turn(from: cam, to: nose) + side)
    }

    func covered(at now: Date) -> Double { profile.covered(at: progress(at: now)) }
    func progress(at now: Date) -> Double { max(0, min(1, now.timeIntervalSince(start) / max(seconds, 1))) }
}

struct Departure: Identifiable, Equatable {
    var id: String
    var block: CalendarBlock
    var tint: Color
}

/// A block that still needs a destination.
struct Draft: Equatable {
    var title: String
    var start: Date
    var end: Date
    var tint: Color
    var sound: SoundChoice = .cabin
    var plane: Airframe = Airframe.all[1]
    /// A calendar block keeps its length; a flight booked by hand can be stretched.
    var fixed = false
    var minutes: Double { end.timeIntervalSince(start) / 60 }
}

enum Stage: Equatable {
    case board            // where you are in the world, nothing booked
    case hangar(Draft)    // circling your own airport, choosing the plane and the length
    case choosing(Draft, Airport)   // swiping through places this block could reach
    case pass(Flight)     // boarding pass printed, waiting to take off
    case flying(Flight)
    case landed(Flight, minutes: Int, drifts: Int)
}

@MainActor
final class AppModel: ObservableObject {
    @Published var stage: Stage = .board
    @Published var departures: [Departure] = []
    @Published var calendarDenied = false
    @Published var now = Date()
    @Published var offCourse = false
    @Published var aircraft = Airframe.named(UserDefaults.standard.string(forKey: "aircraft") ?? "") { didSet { UserDefaults.standard.set(aircraft.id, forKey: "aircraft") } }
    @Published var feed: String = UserDefaults.standard.string(forKey: "feed") ?? ""
    @Published var feedError: String?
    /// Where today's blocks come from: "apple" (the Mac's Calendar), "none" (asked, declined) or "" (not asked yet).
    /// A linked Google address always wins over this.
    @Published var calendarSource: String = UserDefaults.standard.string(forKey: "calendarSource") ?? "" {
        didSet { UserDefaults.standard.set(calendarSource, forKey: "calendarSource") }
    }
    /// Nothing is connected yet, so the idle screen offers to connect a calendar.
    var needsCalendar: Bool {
        feed.isEmpty && calendarSource.isEmpty && EKEventStore.authorizationStatus(for: .event) != .fullAccess
    }

    func useAppleCalendar() {
        calendarSource = "apple"
        Task { await loadCalendar() }
    }

    func skipCalendar() { calendarSource = "none" }

    /// Forget the connected calendar and offer the choice again.
    func changeCalendar() {
        feed = ""
        UserDefaults.standard.removeObject(forKey: "feed")
        feedError = nil
        departures = []
        calendarSource = ""
        relink = true
    }
    /// Set when the owner asks to choose a calendar again, even though the Mac's Calendar is already allowed.
    @Published var relink = false
    @Published var focusReady = false

    let sound = SoundPlayer()
    private let store = EKEventStore()
    private var tick: Timer?
    private var boardedIDs: Set<String> = []
    private var typedDuringDescent = false
    private var drifts = 0
    private var awaySince: Date?
    private var lastFeedLoad = Date.distantPast
    private var unattended: Date?       // set while a picker opened by the calendar waits for someone
    let demo = CommandLine.arguments.contains("--demo")
    /// A test run: silent, and it leaves the calendar and Focus alone.
    static let testing = CommandLine.arguments.contains("--snap")

    /// The airport you are at. Landing anywhere, early or on time, moves you there, and it is remembered between launches.
    /// Kept in memory so that another open copy of the app can never pull you back to where it thinks you are.
    @Published var here: Airport = Airports.byCode[UserDefaults.standard.string(forKey: "here") ?? ""] ?? Airports.byCode["MAD"]! {
        didSet { if !CommandLine.arguments.contains("--shots") { UserDefaults.standard.set(here.code, forKey: "here") } }
    }
    private var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recent") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(8)), forKey: "recent") }
    }

    func start() {
        focusReady = Focus.available()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { FirstClick.enable() }
        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.everySecond() }
        }
        Task { await loadCalendar() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.loadCalendar() }
        }
        if demo { book(title: "Demo flight", minutes: 12, tint: .orange) }
        Feedback.warm()
        Snap.runIfAsked(self)   // short, but flown at the plane's real speed
    }

    /// Google Calendar's "secret address in iCal format": read straight from Google, no Apple Calendar in between.
    func setFeed(_ text: String) {
        feed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(feed, forKey: "feed")
        relink = false
        Task { await loadCalendar() }
    }

    func loadCalendar() async {
        if Self.testing { return }
        lastFeedLoad = Date()
        let cal = Calendar.current
        let from = Date().addingTimeInterval(-4 * 3600)
        let to = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!.addingTimeInterval(12 * 3600)

        if let url = URL(string: feed), url.scheme == "https" {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let text = String(decoding: data, as: UTF8.self)
                guard text.contains("BEGIN:VCALENDAR") else { throw URLError(.cannotParseResponse) }
                feedError = nil
                calendarDenied = false
                departures = ICS.blocks(from: text, in: DateInterval(start: from, end: to))
                    .filter { $0.isFocusBlock && $0.end > Date() }
                    .map { Departure(id: "\($0.title)\($0.start.timeIntervalSince1970)", block: $0, tint: Color(red: 0.26, green: 0.52, blue: 0.96)) }
            } catch {
                feedError = "Couldn't read that calendar address."
            }
            return
        }

        // Only ask for the Mac's Calendar once the owner has chosen it; never out of the blue at first launch.
        guard calendarSource == "apple" || (calendarSource.isEmpty && !relink && EKEventStore.authorizationStatus(for: .event) == .fullAccess) else { return }
        relink = false
        let ok = (try? await store.requestFullAccessToEvents()) ?? false
        calendarDenied = !ok
        guard ok else { return }
        let events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
        departures = events.compactMap { e in
            let guests = (e.attendees ?? []).filter { !$0.isCurrentUser }.count
            let block = CalendarBlock(title: e.title ?? "Untitled", start: e.startDate, end: e.endDate, allDay: e.isAllDay, guests: guests)
            guard block.isFocusBlock, block.end > Date() else { return nil }
            return Departure(id: (e.eventIdentifier ?? e.title ?? "") + "\(e.startDate.timeIntervalSince1970)", block: block,
                             tint: Color(nsColor: e.calendar.color))
        }.sorted { $0.block.start < $1.block.start }
    }

    // MARK: booking

    /// Picked by hand: go and choose where to fly.
    func book(_ d: Departure) {
        boardedIDs.insert(d.id)
        choose(Draft(title: d.block.title, start: max(d.block.start, Date()), end: d.block.end, tint: d.tint, sound: .guess(for: d.block.title), plane: aircraft, fixed: true))
    }

    func book(title: String, minutes: Double, tint: Color = .yellow) {
        choose(Draft(title: title, start: Date(), end: Date().addingTimeInterval(minutes * 60), tint: tint, sound: .guess(for: title), plane: aircraft))
    }

    /// The plane is already chosen on the idle screen, so a click goes straight to how long and where.
    func open(_ d: Departure) { Feedback.press(); book(d) }

    func open(minutes: Double = 50) { Feedback.press(); book(title: "Deep work", minutes: minutes) }

    /// Step two: the plane is chosen, now where to.
    func proceed(title: String) {
        guard case .hangar(var d) = stage else { return }
        if !d.fixed, !title.trimmingCharacters(in: .whitespaces).isEmpty { d.title = title; d.sound = .guess(for: title) }
        choose(d)
    }

    /// One step back.
    func back() {
        unattended = nil
        stage = .board
    }

    /// Worked out once per place, length and plane: it is asked for on every redraw while you swipe through the cards.
    func options(for d: Draft) -> [Airport] {
        let key = "\(here.code) \(d.minutes) \(d.plane.id)"
        if key != optionsKey { optionsKey = key; optionsList = Planner.destinations(from: here, minutes: d.minutes, plane: d.plane, limit: 14) }
        return optionsList
    }
    private var optionsKey = "", optionsList: [Airport] = []

    /// Everything on offer right now, so the map can show them as places to click.
    var offers: [Airport] { if case .choosing(let d, _) = stage { return options(for: d) } else { return [] } }

    private func choose(_ d: Draft) {
        unattended = nil
        stage = .choosing(d, options(for: d)[0])
        front()
    }

    func pick(_ sound: SoundChoice) {
        unattended = nil
        Feedback.tick()
        if case .choosing(var d, let a) = stage { d.sound = sound; stage = .choosing(d, a) }
    }

    /// The plane comes first: it decides how far the block reaches.
    func fly(_ plane: Airframe) {
        unattended = nil
        Feedback.press()
        aircraft = plane
        if case .hangar(var d) = stage { d.plane = plane; stage = .hangar(d) }
        if case .choosing(var d, let a) = stage {
            d.plane = plane
            let o = options(for: d)
            stage = .choosing(d, o.contains(a) ? a : o[0])
        }
    }

    func stretch(by minutes: Double) {
        if case .hangar(var d) = stage, !d.fixed {
            d.end = d.start.addingTimeInterval(max(10, min(240, d.minutes + minutes)) * 60)
            stage = .hangar(d)
            return
        }
        guard case .choosing(var d, let a) = stage, !d.fixed else { return }
        let m = max(10, min(240, d.minutes + minutes))
        d.end = d.start.addingTimeInterval(m * 60)
        let o = options(for: d)
        stage = .choosing(d, o.contains(a) ? a : o[0])
    }

    func look(at airport: Airport) {
        unattended = nil
        if case .choosing(_, let now) = stage, now != airport { Feedback.tick() }
        if case .choosing(let d, _) = stage { stage = .choosing(d, airport) }
    }

    func confirm() {
        guard case .choosing(let d, let dest) = stage else { return }
        makePass(title: d.title, start: Date(), end: Date().addingTimeInterval(d.end.timeIntervalSince(d.start)), tint: d.tint, to: dest, sound: d.sound, plane: d.plane)
    }

    private func front() {
        if CommandLine.arguments.contains("--bench") { return }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
    }

    private func makePass(title: String, start: Date, end: Date, tint: Color, to chosen: Airport? = nil, sound: SoundChoice? = nil, plane: Airframe? = nil) {
        let minutes = end.timeIntervalSince(start) / 60
        let dest = chosen ?? Planner.destination(from: here, minutes: minutes, plane: plane ?? aircraft, avoiding: recent)
        let row = Int.random(in: 1...32), letter = ["A", "C", "D", "F"].randomElement()!
        stage = .pass(Flight(title: title, origin: here, destination: dest, start: start, end: end, tint: tint,
                             seat: String(format: "%02d%@", row, letter), sound: sound ?? .guess(for: title), plane: plane ?? aircraft))
        front()
    }

    func takeOff() {
        guard case .pass(var f) = stage else { return }
        let length = f.seconds
        f.start = Date(); f.end = f.start.addingTimeInterval(length)
        typedDuringDescent = false
        drifts = 0; awaySince = nil; offCourse = false
        Feedback.chime()
        stage = .flying(f)
        if !Self.testing { Focus.set(on: true); self.sound.start(f.sound) }
    }

    func land(early: Bool = false) {
        guard case .flying(let f) = stage else { return }
        Feedback.ding()
        let minutes = Int((Date().timeIntervalSince(f.start) / 60).rounded())
        // you got off the plane at the destination, so that is where you are now, however early you landed
        here = f.destination
        recent = recent + [f.origin.code]
        Log.append(title: f.title, from: f.origin.code, to: f.destination.code, minutes: minutes)
        offCourse = false
        stage = .landed(f, minutes: minutes, drifts: drifts)
        Focus.set(on: false)
        sound.stop()
        NSSound(named: "Glass")?.play()
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss() { stage = .board }

    // MARK: clock

    private func everySecond() {
        now = Date()
        switch stage {
        case .board:
            // A block on the calendar boards itself the moment it starts.
            if let d = departures.first(where: { $0.block.start <= now && $0.block.end > now.addingTimeInterval(600) && !boardedIDs.contains($0.id) }) {
                // a block that starts on its own opens the same picker; nobody there, and it leaves for the first place after 45 s
                book(d)
                unattended = now
            }
            if now.timeIntervalSince(lastFeedLoad) > 300 { Task { await loadCalendar() } }
        case .hangar: break
        case .choosing:
            if let since = unattended, now.timeIntervalSince(since) > 45 { confirm() }
        case .pass(let f):
            // Nobody at the gate: leave on our own after 20 s.
            if now.timeIntervalSince(f.start) > 20 { takeOff() }
        case .flying(let f):
            let p = f.progress(at: now)
            if p >= 1 { land(); return }
            watchForDrift()
            // On descent, land at the first real pause after a burst of work.
            if f.profile.phase(at: p) == .descent {
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                if idle < 5 { typedDuringDescent = true }
                if typedDuringDescent, idle >= 30 { land() }
            }
        case .landed:
            break
        }
    }

    /// Chat and mail apps in front for 20 s count as going off course: one soft tick, one mark on the logbook.
    static let pulls = ["com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp",
                        "ru.keepcoder.Telegram", "com.apple.mail", "com.atebits.Tweetie2", "com.apple.FaceTime"]

    private func watchForDrift() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard Self.pulls.contains(front) else { awaySince = nil; offCourse = false; return }
        if awaySince == nil { awaySince = now }
        if !offCourse, now.timeIntervalSince(awaySince!) >= 20 {
            offCourse = true
            drifts += 1
            NSSound(named: "Tink")?.play()
        }
    }

    var menuTitle: String {
        if case .flying(let f) = stage {
            let left = Int(f.end.timeIntervalSince(now))
            let t = left >= 3600 ? String(format: "%dh%02d", left / 3600, left % 3600 / 60) : String(format: "%d:%02d", left / 60, left % 60)
            return offCourse ? "off course · " + t : t
        }
        return ""
    }
}

/// Focus is switched by two Shortcuts the owner creates once; nothing is changed if they don't exist.
enum Focus {
    static let onName = "WheelsUp On", offName = "WheelsUp Off"

    static func run(_ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = args
        p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func available() -> Bool {
        let names = run(["list"]).split(separator: "\n").map(String.init)
        return names.contains(onName) && names.contains(offName)
    }

    static func set(on: Bool) {
        DispatchQueue.global().async {
            guard available() else { return }
            _ = run(["run", on ? onName : offName])
        }
    }
}

enum Log {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WheelsUp")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("flights.jsonl")
    }

    static func append(title: String, from: String, to: String, minutes: Int) {
        let row: [String: Any] = ["title": title, "from": from, "to": to, "minutes": minutes,
                                  "landed": ISO8601DateFormatter().string(from: Date())]
        guard let data = try? JSONSerialization.data(withJSONObject: row) else { return }
        let line = data + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
}

/// Routes are worked out once per pair of airports.
enum Routes {
    private static var made: [String: Route] = [:]
    private static let lock = NSLock()
    static func between(_ a: Airport, _ b: Airport) -> Route {
        lock.lock(); defer { lock.unlock() }
        let key = a.code + b.code
        if let r = made[key] { return r }
        let r = Route(from: a, to: b)
        made[key] = r
        return r
    }
}


/// `--snap <dir>` photographs the app's own window as it really is on screen, for checking work without a person looking.
/// `--snap-hand` opens the picker the way the "new flight" field does, `--snap-cal` the way a calendar row does.
@MainActor
enum Snap {
    static func runIfAsked(_ model: AppModel) {
        let args = CommandLine.arguments
        if args.contains("--bench") { bench(model); return }
        guard let i = args.firstIndex(of: "--snap"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        after(3) {
            if args.contains("--snap-flight") {
                model.book(title: "Deep work", minutes: 50)
                after(1) { model.confirm() }
                after(4.5) { shoot(dir.appendingPathComponent("live-pass.png")); model.takeOff() }
                for t in stride(from: 8, through: 176, by: 8) {
                    after(4.5 + Double(t)) { shoot(dir.appendingPathComponent(String(format: "live-takeoff-%03d.png", t))) }
                }
                after(184) { NSApp.terminate(nil) }
            } else if args.contains("--snap-idle") {
                after(7) { shoot(dir.appendingPathComponent("live-idle.png")); after(1) { NSApp.terminate(nil) } }
            } else if args.contains("--snap-cal") {
                let now = Date()
                model.book(Departure(id: "snap", block: CalendarBlock(title: "Business math", start: now, end: now.addingTimeInterval(75 * 60), allDay: false, guests: 0), tint: .blue))
                after(6) { shoot(dir.appendingPathComponent("live-picker-calendar.png")); after(1) { NSApp.terminate(nil) } }
            } else {
                model.book(title: "Deep work", minutes: 50)
                after(6) { shoot(dir.appendingPathComponent("live-picker-hand.png")); after(1) { NSApp.terminate(nil) } }
            }
        }
    }

    /// `--bench`: flies in the background while something reads the window the way a dictation or screen-reading app
    /// does, and prints how many times a second the main thread got a turn. Never comes to the front.
    static func bench(_ model: AppModel) {
        after(1) {
            // on screen so it is really drawn, small and in a corner, and never the active app
            for w in NSApp.windows where w.canBecomeMain {
                let f = NSScreen.main?.visibleFrame ?? .zero
                w.setFrame(NSRect(x: f.maxX - 720, y: f.minY, width: 720, height: 460), display: true)
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; w.level = .floating
                w.orderFrontRegardless()
            }
        }
        after(3) {
            model.book(title: "Deep work", minutes: 50)
            after(1) { model.confirm() }
            after(4) { model.takeOff() }
            var turns = 0, reads = 0
            Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { _ in turns += 1 }
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    func walk(_ e: Any, _ depth: Int) {
                        guard depth < 40 else { return }
                        let kids: [Any]
                        if let o = e as? NSAccessibilityProtocol, let k = o.accessibilityChildren() { kids = k } else if let o = e as? NSObject, let k = o.accessibilityAttributeValue(.children) as? [Any] { kids = k } else { return }
                        reads += 1
                        for k in kids { walk(k, depth + 1) }
                    }
                    for w in NSApp.windows { walk(w, 0) }
                }
            }
            after(12) { turns = 0; reads = 0 }
            after(22) { let ws = NSApp.windows.map { "\(type(of: $0)) main=\($0.canBecomeMain) vis=\($0.isVisible) occl=\($0.occlusionState.contains(.visible)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: "; ")
                try? "turns/s=\(turns / 10) nodes/read=\(reads / 100) \(ws)\n".write(toFile: NSTemporaryDirectory() + "wheelsup-bench.txt", atomically: true, encoding: .utf8); NSApp.terminate(nil) }
        }
    }

    static func after(_ s: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated(work) }
    }

    static func shoot(_ url: URL) {
        guard let w = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
        // a window hidden behind others is not drawn by the system, so say so next to the picture
        let line = "\(url.lastPathComponent) visible=\(w.occlusionState.contains(.visible)) active=\(NSApp.isActive)\n"
        let log = url.deletingLastPathComponent().appendingPathComponent("live-log.txt")
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() } else { try? Data(line.utf8).write(to: log) }
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let grab = unsafeBitCast(sym, to: Fn.self)
        guard let img = grab(.null, 1 << 3, UInt32(w.windowNumber), 1 << 0)?.takeRetainedValue() else { return }
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
