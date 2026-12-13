import FlightCore
import MapKit
import SwiftUI

@main
struct WheelsUpApp: App {
    @StateObject private var model = AppModel()

    init() { Shots.runIfAsked() }

    var body: some Scene {
        Window("Wheels Up", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)

        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            Image(systemName: "airplane")
            Text(model.menuTitle)
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) var openWindow

    var body: some View {
        if case .flying(let f) = model.stage {
            Text("\(f.title) → \(f.destination.city)")
            Button("Land now") { model.land(early: true) }
        } else {
            Text("On the ground in \(model.here.city)")
        }
        Button("Show map") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
    }
}

/// `WheelsUp --shots <dir>` draws the hand-made screens to PNG without opening a window.
@MainActor
enum Shots {
    static func runIfAsked() {
        guard let i = CommandLine.arguments.firstIndex(of: "--shots"), CommandLine.arguments.count > i + 1 else { return }
        let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        let f = Flight(title: "Deep work", origin: Airports.byCode["MAD"]!, destination: Airports.byCode["OPO"]!,
                       start: Date(), end: Date().addingTimeInterval(65 * 60), tint: .orange, seat: "14A")
        save(BoardingPass(flight: f).frame(width: 360, height: 330).padding(40).background(Color(white: 0.2)).environment(\.colorScheme, .dark), dir.appendingPathComponent("pass.png"))
        for plane in Airframe.all {
            for (tag, pitch, lift, nose) in [("a-roll", 70.0, 0.0, 0.0), ("b-rotate", 68.0, 0.8, 15.0), ("c-climb", 62.0, 3.5, 15.0)] {
                let img = PlaneScene.snapshot(plane, pitch: pitch, lift: lift, nose: nose, size: CGSize(width: 560, height: 560))
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("plane-\(plane.id)-\(tag).png"))
                }
            }
            if let tiff = PlaneScene.snapshot(plane, pitch: 30, lift: 3.5, zoom: PlaneScene.room, shadow: false, trails: true, size: CGSize(width: 500, height: 500)).tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: dir.appendingPathComponent("air-\(plane.id).png")) }
            Thumbs.shared.images[plane.id] = PlaneScene.snapshot(plane, pitch: 74, lift: 0, yaw: 2.25, zoom: 3.7 * max(plane.size, 0.7), shadow: false, size: CGSize(width: 320, height: 150))
        }
        let m0 = AppModel()
        save(PlaneRow(chosen: Airframe.named("concorde")).environmentObject(m0).padding(30).background(Color(red: 0.10, green: 0.22, blue: 0.36)).environment(\.colorScheme, .dark), dir.appendingPathComponent("picker.png"))
        var ff = f; ff.plane = Airframe.named("g550"); ff.start = Date().addingTimeInterval(-1800)
        m0.stage = .flying(ff)
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("flying.png"))
        for t in [3.0, 25, 45, 70, 1500] {
            let img = PlaneView.still(f, after: t, size: CGSize(width: 960, height: 600))
            if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: dir.appendingPathComponent("drive-\(Int(t)).png")) }
        }
        // the range ring on the globe for a long reach, to check the whole ring is in view
        for km in [3000.0, 7200, 9000] {
            let home = Airports.byCode["MAD"]!
            guard let cam = FlightMap.Driver.globeView(home: home.coordinate, reachKm: km) else { continue }
            let o = MKMapSnapshotter.Options(); o.camera = cam; o.size = CGSize(width: 960, height: 600)
            o.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
            var done = false
            MKMapSnapshotter(options: o).start { shot, _ in
                if let shot {
                    let img = NSImage(size: o.size)
                    img.lockFocus()
                    shot.image.draw(in: NSRect(origin: .zero, size: o.size))
                    NSColor.systemYellow.setFill()
                    for b in stride(from: 0.0, to: 360.0, by: 4) {
                        let q = shot.point(for: Geo.destination(from: home.coordinate, bearing: b, km: km).cl)
                        NSBezierPath(ovalIn: NSRect(x: q.x - 3, y: o.size.height - q.y - 3, width: 6, height: 6)).fill()
                    }
                    img.unlockFocus()
                    if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: dir.appendingPathComponent("ring-\(Int(km)).png")) }
                }
                done = true
            }
            let until = Date().addingTimeInterval(20)
            while !done && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        }
        site(dir, flight: f)
        RouteMap.look = "line"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("flying-line.png"))
        RouteMap.look = "globe"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("flying-globe.png"))
        RouteMap.look = "map"
        TimeLeft.look = "words"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("time-words.png"))
        TimeLeft.look = "clock"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("time-clock.png"))
        TimeLeft.look = "label"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("time-label.png"))
        TimeLeft.look = "bar"
        hosted(FlyingView(flight: ff).environmentObject(m0).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.42, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("time-bar.png"))
        TimeLeft.look = UserDefaults.standard.string(forKey: "timeView") ?? "bar"
        save(HStack(spacing: 14) {
            DestinationCard(airport: Airports.byCode["NCE"]!, from: f.origin, plane: Airframe.named("b787"), active: true)
            DestinationCard(airport: Airports.byCode["FCO"]!, from: f.origin, plane: Airframe.named("pc12"), active: false)
        }.padding(30).background(Color(red: 0.10, green: 0.22, blue: 0.36)).environment(\.colorScheme, .dark), dir.appendingPathComponent("cards.png"))
        let sp = SoundPlayer(); sp.choice = .cabin; sp.playing = true
        save(Disc(sound: sp).padding(30).background(Color(red: 0.10, green: 0.22, blue: 0.36)).environment(\.colorScheme, .dark), dir.appendingPathComponent("disc.png"))
        for plane in Airframe.all { Thumbs.shared.sides[plane.id] = Thumbs.side(plane) }
        m0.stage = .hangar(Draft(title: "Deep work", start: Date(), end: Date().addingTimeInterval(3000), tint: .yellow, plane: m0.aircraft))
        if case .hangar(let d) = m0.stage {
            hosted(HangarView(draft: d).environmentObject(m0).frame(width: 1280, height: 800)
                .background(Color(red: 0.29, green: 0.36, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("hangar.png"))
        }
        m0.stage = .board
        hosted(BoardView().environmentObject(m0).frame(width: 1280, height: 800)
            .background(Color(red: 0.29, green: 0.36, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("board.png"))
        let d = Draft(title: f.title, start: Date(), end: Date().addingTimeInterval(3900), tint: .orange)
        let m = AppModel()
        hosted(ChooserView(draft: d, picked: m.options(for: d)[0]).overlay(alignment: .trailing) { PlaneDrawer(chosen: d.plane).padding(.trailing, 18).padding(.bottom, 120) }.environmentObject(m).frame(width: 1280, height: 800)
            .background(LinearGradient(colors: [Color(red: 0.78, green: 0.70, blue: 0.50), Color(red: 0.10, green: 0.22, blue: 0.36)], startPoint: .topTrailing, endPoint: .bottomLeading)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("chooser.png"))
        let sample = Logbook.totals([("MAD", "OPO", 65), ("OPO", "LHR", 90), ("LHR", "KEF", 120), ("KEF", "JFK", 180), ("MAD", "FCO", 75), ("FCO", "ATH", 60), ("MAD", "LPA", 110), ("LHR", "CPH", 55)].map { LoggedFlight(from: $0.0, to: $0.1, minutes: $0.2) })
        hosted(LogbookView(totals: sample, close: {}).frame(width: 1280, height: 800).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("logbook.png"), wait: 6)
        hosted(LogbookPill(totals: sample, open: {}).padding(40).background(Color(red: 0.16, green: 0.3, blue: 0.42)).environment(\.colorScheme, .dark), size: CGSize(width: 360, height: 140), dir.appendingPathComponent("logbook-pill.png"))
        for i in Intro.cards.indices {
            hosted(Intro(done: {}, step: i).frame(width: 1280, height: 800).background(Color(red: 0.29, green: 0.36, blue: 0.24)).environment(\.colorScheme, .dark),
                   size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("intro-\(i + 1).png"))
        }
        // the calendar help, as a newcomer sees it
        let fresh = AppModel(); fresh.feed = ""; fresh.calendarSource = ""; fresh.relink = true; fresh.departures = []
        fresh.stage = .board
        hosted(BoardView().environmentObject(fresh).frame(width: 1280, height: 800)
            .background(Color(red: 0.29, green: 0.36, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 1280, height: 800), dir.appendingPathComponent("setup.png"))
        hosted(CalendarSetup(google: true).environmentObject(fresh).frame(width: 380).padding(24).glass(in: RoundedRectangle(cornerRadius: 30, style: .continuous)).padding(30)
            .background(Color(red: 0.29, green: 0.36, blue: 0.24)).environment(\.colorScheme, .dark), size: CGSize(width: 500, height: 640), dir.appendingPathComponent("setup-google.png"))
        exit(0)
    }

    /// Draws a screen through a real, never-shown window, so text fields and other system controls come out too.
    /// Apple's satellite picture of the ground under a flight at its halfway point, seen from the chase camera.
    static func satellite(over flight: Flight, size: CGSize) -> NSImage? {
        let a = flight.origin.coordinate, b = flight.destination.coordinate
        return satellite(at: Coordinate(lat: (a.lat + b.lat) / 2, lon: (a.lon + b.lon) / 2), from: 30_000, pitch: 60, heading: Geo.bearing(from: a, to: b), size: size)
    }

    /// Apple's satellite picture of one spot, for screenshots that have no live map behind them.
    static func satellite(at centre: Coordinate, from distance: Double, pitch: Double, heading: Double, size: CGSize) -> NSImage? {
        let options = MKMapSnapshotter.Options()
        options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
        options.camera = MKMapCamera(lookingAtCenter: centre.cl, fromDistance: distance, pitch: pitch, heading: heading)
        options.size = size
        var picture: NSImage?, finished = false
        MKMapSnapshotter(options: options).start { shot, _ in picture = shot?.image; finished = true }
        let limit = Date().addingTimeInterval(25)
        while !finished && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        return picture
    }

    /// The screens of one trip, Madrid to Porto, over real ground: the pictures the website and README use.
    static func site(_ dir: URL, flight f: Flight) {
        let full = CGSize(width: 1280, height: 800), mad = f.origin.coordinate, opo = f.destination.coordinate
        func shot<V: View>(_ name: String, _ ground: NSImage?, @ViewBuilder _ screen: () -> V) {
            guard let ground else { return }
            hosted(ZStack { Image(nsImage: ground).resizable().frame(width: 1280, height: 800); screen() }
                .frame(width: 1280, height: 800).environment(\.colorScheme, .dark), size: full, dir.appendingPathComponent(name))
        }
        let m = AppModel(); m.here = f.origin; m.feed = ""; m.calendarSource = "none"; m.relink = false
        let plan: [(String, Double, Double, Color)] = [("Write the proposal", 20, 50, .orange), ("Deep work", 120, 90, .blue), ("Review designs", 300, 45, .green)]
        var list: [Departure] = []
        for (i, d) in plan.enumerated() {
            let start = Date().addingTimeInterval(d.1 * 60)
            list.append(Departure(id: "site\(i)", block: CalendarBlock(title: d.0, start: start, end: start.addingTimeInterval(d.2 * 60), allDay: false, guests: 0), tint: d.3))
        }
        m.departures = list
        m.stage = .board
        shot("site-board.png", satellite(at: mad, from: 2_600_000, pitch: 0, heading: 0, size: full)) { BoardView().environmentObject(m) }
        let d = Draft(title: "Deep work", start: Date(), end: Date().addingTimeInterval(3900), tint: .orange)
        shot("site-choose.png", satellite(at: Geo.point(from: mad, to: opo, fraction: 0.5), from: 1_700_000, pitch: 0, heading: 0, size: full)) {
            ChooserView(draft: d, picked: m.options(for: d)[0]).overlay(alignment: .trailing) { PlaneDrawer(chosen: d.plane).padding(.trailing, 18).padding(.bottom, 120) }.environmentObject(m)
        }
        shot("site-pass.png", satellite(at: mad, from: 7_000, pitch: 45, heading: 30, size: full)) {
            BoardingPass(flight: f).frame(width: 360, height: 330).shadow(color: .black.opacity(0.5), radius: 30, y: 16)
        }
        var ff = f; ff.start = Date().addingTimeInterval(-1800); m.stage = .flying(ff)
        let craft = PlaneScene.snapshot(ff.plane, pitch: 30, lift: 3.5, shadow: false, size: CGSize(width: 620, height: 620))
        let ground = satellite(over: ff, size: full)
        shot("site-fly.png", ground) { Image(nsImage: craft).offset(y: 10); FlyingView(flight: ff).environmentObject(m) }
        shot("site-land.png", satellite(at: opo, from: 9_000, pitch: 0, heading: 0, size: full)) { LandedView(flight: f, minutes: 65, drifts: 0).environmentObject(m) }
        // the opening picture comes in two pieces, so the website can slide the ground under a still plane
        func write(_ image: NSImage, _ name: String, jpeg: Bool) {
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
            try? rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.8] : [:])?.write(to: dir.appendingPathComponent(name))
        }
        if let land = satellite(at: Geo.point(from: mad, to: opo, fraction: 0.45), from: 60_000, pitch: 0, heading: Geo.bearing(from: mad, to: opo), size: CGSize(width: 1500, height: 2400)) {
            write(land, "site-ground.jpg", jpeg: true)
        }
        // every plane for the top of the page, the same size on screen, with its lights and trails
        for plane in Airframe.all {
            write(PlaneScene.snapshot(plane, pitch: 30, lift: 3.5, zoom: 10.5 * plane.size, shadow: false, trails: true, size: CGSize(width: 1500, height: 1500)), "site-plane-\(plane.id).png", jpeg: false)
        }
        // nose-on from the runway, for the foot of the page
        write(PlaneScene.snapshot(Airframe.named("b787"), pitch: 86, lift: 0, yaw: .pi, zoom: 6.4, shadow: false, size: CGSize(width: 2000, height: 900)), "site-nose.png", jpeg: false)
    }

    static func hosted<V: View>(_ view: V, size: CGSize, _ url: URL, wait: Double = 1.5) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))      // let it appear and settle
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func save<V: View>(_ view: V, _ url: URL) {
        let r = ImageRenderer(content: view)
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}
