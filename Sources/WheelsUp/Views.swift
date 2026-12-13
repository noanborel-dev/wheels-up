import FlightCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            FlightMap(stage: model.stage, home: model.here, offers: model.offers) { a in withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { model.look(at: a) } }
                // the map runs a little past the window top and bottom, which keeps its centre and puts its corner badge out of sight
                .padding(.vertical, -FlightMap.overhang).ignoresSafeArea()
            switch model.stage {
            case .board: BoardView().transition(.opacity)
            case .hangar(let d): HangarView(draft: d).transition(.opacity)
            case .choosing(let d, let dest):
                ChooserView(draft: d, picked: dest)
                    .overlay(alignment: .trailing) { PlaneDrawer(chosen: d.plane).padding(.trailing, 18).padding(.bottom, 120) }
                    .transition(.opacity)
            case .pass(let f): PassStage(flight: f).transition(.opacity)
            case .flying(let f): FlyingView(flight: f).transition(.opacity)
            case .landed(let f, let minutes, let drifts): LandedView(flight: f, minutes: minutes, drifts: drifts).transition(.opacity)
            }
        }
        .overlay { if intro { Intro { withAnimation(.easeOut(duration: 0.35)) { intro = false }; UserDefaults.standard.set(true, forKey: "introSeen") } .transition(.opacity) } }
        .animation(.easeInOut(duration: 0.3), value: model.stage.kind)
        .preferredColorScheme(.dark)
    }

    /// Shown once, the first time the app opens. `--intro` shows it again.
    @State private var intro = !AppModel.testing && (!UserDefaults.standard.bool(forKey: "introSeen") || CommandLine.arguments.contains("--intro"))
}

/// The whole app in four cards, under a minute. Skippable at any point; Return or the right arrow moves on.
struct Intro: View {
    var done: () -> Void
    @State var step = 0

    static let cards: [(icon: String, title: String, words: String)] = [
        ("airplane.departure", "Every work block is a flight", "Choose how long you want to focus. The flight lasts exactly that long."),
        ("globe.europe.africa.fill", "Faster plane, farther away", "Your plane and your time decide which airports are in reach. Pick one and tear off the boarding pass."),
        ("calendar", "Your calendar can board you", "Connect it on the first screen and your focus blocks appear as flights. Or skip it and start one by hand."),
        ("headphones", "Then just work", "Cabin hum, rain or Spotify plays while you fly. Wander off to other apps and you drift off course."),
    ]

    var body: some View {
        let card = Self.cards[step], last = step == Self.cards.count - 1
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()
            VStack(spacing: 0) {
                Image(systemName: card.icon).font(.system(size: 46, weight: .semibold)).frame(height: 64)
                Text(card.title).font(.system(size: 34, weight: .bold)).multilineTextAlignment(.center).padding(.top, 18)
                Text(card.words).font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10).frame(height: 84, alignment: .top)
                HStack(spacing: 8) {
                    ForEach(Self.cards.indices, id: \.self) { i in
                        Capsule().fill(.white.opacity(i == step ? 1 : 0.3)).frame(width: i == step ? 22 : 8, height: 8)
                    }
                }
                .padding(.top, 14)
                HStack {
                    Button("Skip") { done() }.buttonStyle(.plain)
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                        .opacity(last ? 0 : 1).disabled(last)
                    Spacer()
                    Button { next() } label: {
                        Text(last ? "Start flying" : "Next").font(.system(size: 18, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 28).frame(height: 50).background(.white, in: Capsule())
                    }
                    .buttonStyle(Press()).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 28)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 44).padding(.top, 40).padding(.bottom, 32)
            .frame(width: 560)
            // a plain dark card: glass over the moving map made every click wait for a redraw
            .background(Color(red: 0.09, green: 0.10, blue: 0.12), in: RoundedRectangle(cornerRadius: 40, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
        }
        .onKeyPress(.rightArrow) { next(); return .handled }
        .onKeyPress(.escape) { done(); return .handled }
        .focusable().focusEffectDisabled()
    }

    func next() {
        Feedback.tick()
        if step == Self.cards.count - 1 { done() } else { step += 1 }
    }
}

// MARK: departures board

struct BoardView: View {
    @EnvironmentObject var model: AppModel
    @State private var shown = false
    @State private var logbook = false
    @State private var totals = LogbookTotals()

    var body: some View {
        ZStack(alignment: .topLeading) {
            // so the type reads over any ground
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            // where you are, and the time
            VStack(alignment: .leading, spacing: 2) {
                Text(model.now.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                    .contentTransition(.numericText())
                Text(model.here.city).font(.system(size: 76, weight: .bold)).tracking(-2)
                Text(nextLine).font(.system(size: 22, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    .contentTransition(.numericText())
            }
            .shadow(color: .black.opacity(0.5), radius: 12, y: 2)
            .padding(.leading, 40).padding(.top, 48).padding(.trailing, 40)
            .opacity(shown ? 1 : 0).offset(y: shown ? 0 : -12)

            VStack(alignment: .leading, spacing: 14) {
                Spacer()
                departures
            }
            .frame(width: 420)
            .padding(.leading, 28).padding(.bottom, 28)
            .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 20)

            // the one thing to do here
            Button { model.open() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "airplane.departure").font(.system(size: 20, weight: .semibold))
                    Text("Start a flight").font(.system(size: 22, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 34).frame(height: 68)
                .glass(in: Capsule(), interactive: true)
            }
            .buttonStyle(Press()).keyboardShortcut(.defaultAction)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 36)
            .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 20)

            // your plane: one lit, the rest dimmed, remembered until you change it
            PlaneColumn(chosen: model.aircraft)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, 24)
                .opacity(shown ? 1 : 0).offset(x: shown ? 0 : 24)

            // how far you have flown so far; the logbook opens from here
            LogbookPill(totals: totals) { withAnimation(.easeOut(duration: 0.25)) { logbook = true } }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 24).padding(.top, 40)
                .opacity(shown ? 1 : 0)
            if logbook { LogbookView(totals: totals) { withAnimation(.easeOut(duration: 0.25)) { logbook = false } }.transition(.opacity) }
        }
        .onAppear { totals = Logbook.totals(Log.flights()); withAnimation(.spring(response: 0.7, dampingFraction: 0.85).delay(0.15)) { shown = true } }
    }

    var nextLine: String {
        guard let d = model.departures.first(where: { $0.block.end > model.now }) else { return "Nothing scheduled" }
        let mins = Int((d.block.start.timeIntervalSince(model.now) / 60).rounded(.up))
        if mins <= 0 { return "Now boarding" }
        return "Next flight in \(mins >= 60 ? "\(mins / 60) h \(mins % 60) min" : "\(mins) min")"
    }

    @ViewBuilder var departures: some View {
        let rows = Array(model.departures.prefix(4))
        let setup = model.needsCalendar || model.relink || model.feedError != nil || (model.calendarDenied && model.calendarSource == "apple")
        if !rows.isEmpty || setup {
            VStack(alignment: .leading, spacing: 2) {
                if setup { CalendarSetup().padding(14) }
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, d in
                    Button { model.open(d) } label: { DepartureRow(d: d, next: i == 0) }.buttonStyle(Press())
                }
            }
            .padding(10)
            .glass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .contextMenu { Button("Change calendar…") { model.changeCalendar() } }
        }
    }
}

/// Step one of a flight: circling your own airport, choosing the plane and how long.
struct HangarView: View {
    @EnvironmentObject var model: AppModel
    var draft: Draft
    @State private var title = ""
    @State private var shown = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.5), .clear, .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 6) {
                if draft.fixed {
                    Text(draft.title).font(.system(size: 34, weight: .bold)).lineLimit(1)
                } else {
                    TextField("What are you working on?", text: $title)
                        .textFieldStyle(.plain).font(.system(size: 34, weight: .bold)).multilineTextAlignment(.center)
                        .onSubmit { model.proceed(title: title) }
                }
                Text("Choose your plane").font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
            .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
            .padding(.horizontal, 120).padding(.top, 44)
            .frame(maxHeight: .infinity, alignment: .top)

            Button { model.back() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)).frame(width: 44, height: 44).glass(in: Circle(), interactive: true)
            }
            .buttonStyle(Press())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 20).padding(.top, 34)

            PlaneColumn(chosen: draft.plane)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, 24)
                .offset(x: shown ? 0 : 24)

            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(Int(draft.minutes.rounded())) min").font(.system(size: 44, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                    Text("\(Int(draft.plane.rangeKm(minutes: draft.minutes))) km").font(.system(size: 24, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.7)).contentTransition(.numericText())
                }
                if !draft.fixed {
                    TimeRuler(minutes: draft.minutes) { by in withAnimation(.snappy(duration: 0.2)) { model.stretch(by: by) } }
                        .frame(width: 420, height: 38)
                }
                Button { model.proceed(title: title) } label: {
                    HStack(spacing: 10) { Text("Choose destination"); Image(systemName: "arrow.right") }
                        .font(.system(size: 20, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 30).frame(height: 58)
                        .background(LinearGradient(colors: [.white, Color(white: 0.88)], startPoint: .top, endPoint: .bottom), in: Capsule())
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                }.buttonStyle(Press()).keyboardShortcut(.defaultAction).padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 30).padding(.vertical, 22)
            .glass(in: RoundedRectangle(cornerRadius: 36, style: .continuous))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 30)
            .offset(y: shown ? 0 : 20)
        }
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.85).delay(0.1)) { shown = true } }
    }
}

struct DepartureRow: View {
    var d: Departure
    var next = false
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Text(d.block.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(next ? 1 : 0.65))
                .frame(width: 84, alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(d.tint).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.block.title).font(.system(size: 18, weight: next ? .bold : .semibold)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer()
            Text("\(Int(d.block.minutes)) min").font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(hover ? 0.9 : 0.25))
                .offset(x: hover ? 2 : 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.white.opacity(hover ? 0.14 : (next ? 0.07 : 0)), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

/// The journey at a glance, down the left edge: where you left from at the bottom, where you are going at the top,
/// and a small plane climbing the line between them as the distance is flown.
struct JourneyLine: View {
    var from: String
    var to: String
    var done: Double        // share of the distance flown, 0...1

    var body: some View {
        VStack(spacing: 8) {
            Text(to).font(.system(size: 11, weight: .bold, design: .monospaced))
            GeometryReader { geo in
                let h = geo.size.height, y = h * (1 - CGFloat(max(0, min(1, done))))
                ZStack(alignment: .top) {
                    Capsule().fill(.white.opacity(0.25)).frame(width: 2)
                    Capsule().fill(.white).frame(width: 2, height: max(0, h - y)).offset(y: y)
                    Circle().fill(.white).frame(width: 5, height: 5).offset(y: -2.5)
                    Circle().fill(.white).frame(width: 5, height: 5).offset(y: h - 2.5)
                    Image(systemName: "airplane").font(.system(size: 15, weight: .semibold)).rotationEffect(.degrees(-90))
                        .shadow(color: .black.opacity(0.6), radius: 4)
                        .offset(y: y - 9)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(width: 24, height: 220)
            Text(from).font(.system(size: 11, weight: .bold, design: .monospaced)).opacity(0.6)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 6)
    }
}

// MARK: boarding pass

struct PassStage: View {
    @EnvironmentObject var model: AppModel
    var flight: Flight
    @State private var fed = 0.0        // 0...1, how much paper is out of the slot
    @State private var printing = false
    @State private var ready = false
    @State private var tear = 0.0       // how far the stub has been pulled sideways, in points
    @State private var torn = false
    @State private var nudge = false
    @State private var ticks = 0
    let height = 330.0
    let cut = 257.0                     // the perforation
    let width = 360.0

    var body: some View {
        let pass = BoardingPass(flight: flight).frame(width: width, height: height)
        let pull = min(1, abs(tear) / 150)
        ZStack(alignment: .top) {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 0) {
                // the printer's mouth, lit while the head is running
                Capsule().fill(.black).frame(width: 400, height: 8)
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                    .overlay(Capsule().fill(flight.tint).frame(width: 360, height: 2).blur(radius: 2).opacity(printing ? 0.9 : 0))
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 3)
                    .zIndex(1)
                ZStack(alignment: .top) {
                    // the part you keep
                    pass.mask(alignment: .top) { Rectangle().frame(height: cut) }
                        .offset(y: torn ? -26 : 0)
                        .opacity(torn ? 0 : 1)
                    // the stub you tear off: it hinges on the corner you are pulling away from, then drops
                    pass.mask(alignment: .bottom) { Rectangle().frame(height: height - cut) }
                        .rotationEffect(.degrees(tear * 0.07 + (torn ? (tear < 0 ? -24 : 24) : 0)), anchor: UnitPoint(x: tear >= 0 ? 1 : 0, y: cut / height))
                        .offset(x: tear * 0.22 + (torn ? (tear < 0 ? -90 : 90) : 0), y: pull * 10 + (torn ? 420 : 0))
                        .offset(x: nudge ? 5 : 0)
                        .opacity(torn ? 0 : 1)
                    Color.clear.contentShape(Rectangle())
                        .frame(width: width, height: height - cut + 24).offset(y: cut - 12)
                        .gesture(pulling)
                        .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
                }
                .frame(width: width, height: height)
                .offset(y: -height * (1 - fed))
                .frame(width: 380, height: height + 30, alignment: .top)
                .mask(alignment: .top) { Rectangle().frame(width: 1400, height: ready ? 1600 : height + 30) }
                .offset(y: -4)
                .shadow(color: .black.opacity(0.35 * fed), radius: 18, y: 12)
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                        Text("Tear off the stub to board")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85 - 0.6 * pull))
                    let left = max(0, 20 - Int(model.now.timeIntervalSince(flight.start)))
                    Button("Boards by itself in \(left) s · cancel") { model.dismiss() }
                        .buttonStyle(Press()).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    Button("") { rip(tear < 0 ? -1 : 1) }.keyboardShortcut(.defaultAction).opacity(0).frame(height: 0)
                }
                .padding(.top, -6)
                .opacity(ready && !torn ? 1 : 0)
                .offset(y: ready ? 0 : 10)
            }
            .padding(.top, 70)
        }
        .onAppear(perform: print)
    }

    /// The stub follows the pointer one to one; let go past halfway, or flick it, and it comes off.
    var pulling: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { g in
                guard ready, !torn else { return }
                tear = g.translation.width
                let step = Int(abs(tear) / 22)
                if step != ticks { ticks = step; NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
            .onEnded { g in
                guard ready, !torn else { return }
                if abs(g.translation.width) > 130 || abs(g.predictedEndTranslation.width) > 260 { rip(g.translation.width < 0 ? -1 : 1) }
                else { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { tear = 0 } }
            }
    }

    /// A steady feed at the printer's own speed, a tick under the finger per line, then the stub asks to be pulled.
    func print() {
        let seconds = 2.2
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            printing = true
            withAnimation(.linear(duration: seconds)) { fed = 1 }
            for i in 0..<14 {
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds * Double(i) / 14) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                withAnimation(.easeOut(duration: 0.3)) { printing = false }
                withAnimation(.easeOut(duration: 0.45)) { ready = true }
                withAnimation(.easeInOut(duration: 0.5).repeatCount(4, autoreverses: true).delay(0.5)) { nudge = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { withAnimation(.easeOut(duration: 0.3)) { nudge = false } }
            }
        }
    }

    func rip(_ side: Double) {
        guard ready, !torn else { return }
        if tear == 0 { tear = side }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        withAnimation(.easeIn(duration: 0.5)) { torn = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.takeOff() }
    }
}

struct BoardingPass: View {
    var flight: Flight

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            flight.tint.frame(height: 6)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("PASSENGER IS HERE TO").font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                    Text(flight.title).font(.system(size: 24, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                }
                HStack(alignment: .firstTextBaseline) {
                    code(flight.origin)
                    Spacer()
                    VStack(spacing: 2) {
                        Image(systemName: "airplane").font(.system(size: 13)).foregroundStyle(.secondary)
                        Text(duration).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    code(flight.destination, trailing: true)
                }
                HStack {
                    field("SEAT", flight.seat)
                    Spacer()
                    field("LANDS", flight.end.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    field("DISTANCE", "\(Int(flight.km)) km", trailing: true)
                }
            }
            .padding(22)
            Spacer(minLength: 0)
            Line().stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(.white.opacity(0.25)).frame(height: 1)
            Barcode(seed: flight.title + flight.destination.code).frame(height: 44).padding(.horizontal, 22).padding(.vertical, 14)
        }
        .background(Color(white: 0.11))
        .clipShape(TicketShape(notchY: 330 - 73), style: FillStyle(eoFill: true))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }

    var duration: String {
        let m = Int((flight.seconds / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    func code(_ a: Airport, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 0) {
            Text(a.code).font(.system(size: 34, weight: .bold, design: .monospaced))
            Text(a.city).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    func field(_ label: String, _ value: String, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            Text(label).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 14, weight: .semibold, design: .monospaced))
        }
    }
}

struct Line: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: .init(x: 0, y: r.midY)); $0.addLine(to: .init(x: r.maxX, y: r.midY)) } }
}

struct TicketShape: Shape {
    var notchY: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: 14, style: .continuous)
        p.addEllipse(in: CGRect(x: -9, y: notchY - 9, width: 18, height: 18))
        p.addEllipse(in: CGRect(x: r.maxX - 9, y: notchY - 9, width: 18, height: 18))
        return p
    }
}

struct Barcode: View {
    var seed: String
    var body: some View {
        Canvas { ctx, size in
            var state = UInt64(5381)
            for b in seed.utf8 { state = state &* 33 &+ UInt64(b) }
            var x = 0.0
            while x < size.width {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let w = Double(1 + (state >> 33) % 4)
                if (state >> 40) % 2 == 0 { ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(.white.opacity(0.9))) }
                x += w
            }
        }
    }
}

// MARK: in the air

struct FlyingView: View {
    @Environment(\.controlActiveState) private var focus
    @EnvironmentObject var model: AppModel
    var flight: Flight
    @State private var hovering = false

    var body: some View {
        let p = flight.progress(at: model.now)
        ZStack {
            // The plane draws itself: its own loop on the graphics card works out where it is before each frame. Nothing here
            // is redrawn per frame, so the rest of the window (and anything reading it, like a dictation app) is left alone.
            // 60 a second in front (never the 120 a fast display would ask for), 20 while another app is in use.
            PlaneView(plane: flight.plane, pitch: flight.profile.pitch(at: p), lift: flight.profile.lift01(at: p),
                      fps: focus == .inactive ? 20 : 60, drive: PlaneView.driver(for: flight))
            .allowsHitTesting(false)
            if model.offCourse {
                VStack {
                    Text("Off course. Back to “\(flight.title)”.")
                        .font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).padding(.vertical, 9)
                        .glass(in: Capsule()).padding(.top, 24)
                    Spacer()
                }.transition(.move(edge: .top).combined(with: .opacity))
            }
            // Two numbers, nothing else: time left and distance left.
            VStack {
                HStack(alignment: .top) {
                    Disc(sound: model.sound)
                    Spacer()
                    if hovering { pill("Land now") { model.land(early: true) }.transition(.opacity) }
                }
                Spacer()
                HStack(alignment: .bottom) {
                    TimeLeft(seconds: Int(flight.end.timeIntervalSince(model.now)), done: p, offCourse: model.offCourse)
                    Spacer()
                    HStack(spacing: 18) {
                        Dial(name: "Altitude", value: (Int(flight.profile.altitudeM(at: p)) / 50 * 50).formatted(), unit: "m",
                             share: flight.profile.altitudeM(at: p) / flight.plane.cruiseAltM)
                        Dial(name: "Speed", value: "\(Int(flight.profile.speedKmh(at: p)) / 5 * 5)", unit: "km/h",
                             share: flight.profile.speedKmh(at: p) / flight.plane.cruiseKmh)
                    }
                    .animation(.linear(duration: 1), value: model.now)
                    RouteMap(flight: flight, covered: flight.profile.covered(at: p)).padding(.leading, 18)
                }
            }
            .padding(30)
            .background(LinearGradient(colors: [.clear, .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        }
        .onHover { h in withAnimation(.easeInOut(duration: 0.25)) { hovering = h } }
    }

    /// Lean into the turn: up to 22 degrees, from how fast the heading is changing.
    func pill(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 17, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 22).padding(.vertical, 12)
                .glass(in: Capsule())
        }.buttonStyle(Press())
    }
}

/// One glass dial: an arc that fills as the number grows, the number big in the middle.
/// The one big line of the flight: how long is left.
struct TimeLeft: View {
    var seconds: Int
    var done = 0.0          // share of the block already flown
    var offCourse = false
    /// Which look: "words" (1 h 04 min left), "clock" (1:04:32), "label" (TIME LEFT above), "bar" (with a progress line)
    nonisolated(unsafe) static var look = UserDefaults.standard.string(forKey: "timeView") ?? "bar"

    private let big = Font.system(size: 76, weight: .bold, design: .rounded), small = Font.system(size: 34, weight: .bold, design: .rounded)

    @ViewBuilder private var amount: some View {
        let s = max(0, seconds)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if s >= 3600 {
                Text("\(s / 3600)").font(big); Text("h").font(small)
                Text(String(format: "%02d", s % 3600 / 60)).font(big).padding(.leading, 6); Text("min").font(small)
            } else if s >= 60 {
                Text("\(s / 60)").font(big); Text("min").font(small)
            } else {
                Text("\(s)").font(big); Text("s").font(small)
            }
        }
    }

    var body: some View {
        let s = max(0, seconds)
        VStack(alignment: .leading, spacing: 0) {
            if offCourse { Text("Off course").font(.system(size: 20, weight: .bold)).foregroundStyle(.orange) }
            switch Self.look {
            case "clock":
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)).font(big)
                    Text("left").font(small).opacity(0.75)
                }
            case "label":
                Text("TIME LEFT").font(.system(size: 17, weight: .bold)).kerning(2.5).opacity(0.8).padding(.bottom, -4)
                amount
            case "bar":
                HStack(alignment: .firstTextBaseline, spacing: 12) { amount; Text("left").font(small).opacity(0.75) }
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25)).frame(width: 360, height: 6)
                    Capsule().fill(.white).frame(width: 360 * max(0.02, min(1, done)), height: 6)
                }
                .padding(.top, 2).padding(.bottom, 8)
            default:
                HStack(alignment: .firstTextBaseline, spacing: 12) { amount; Text("left").font(small).opacity(0.75) }
            }
        }
        .monospacedDigit().contentTransition(.numericText())
        .foregroundStyle(.white).shadow(color: .black.opacity(0.45), radius: 12, y: 2)
        .lineLimit(1).fixedSize()
    }
}

struct Dial: View {
    var name: String, value: String, unit: String
    var share: Double
    var plane = false
    var body: some View {
        let f = max(0, min(1, share)) * 0.75
        VStack(spacing: 8) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(.white.opacity(0.18), style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: max(0.001, f)).stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(135))
                if plane {
                    // a small plane rides the tip of the arc, from departure round to arrival
                    Image(systemName: "airplane").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(90)).offset(y: -47).rotationEffect(.degrees(225 + f * 360))
                        .shadow(color: .black.opacity(0.5), radius: 3)
                }
                VStack(spacing: -2) {
                    Text(value).font(.system(size: 25, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(unit).font(.system(size: 14, weight: .bold, design: .rounded)).opacity(0.7)
                }
                .foregroundStyle(.white).padding(.horizontal, 16)
            }
            .padding(12).frame(width: 118, height: 118)
            // a plain dark disc, not live glass: glass re-reads the moving map behind it every frame
            .background(.black.opacity(0.32), in: Circle())
            Text(name).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
        }
    }
}

struct LandedView: View {
    @EnvironmentObject var model: AppModel
    var flight: Flight
    var minutes: Int
    var drifts: Int

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 6) {
                Text("Landed in \(flight.destination.city)").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                Text("\(minutes) min on “\(flight.title)”. " + (drifts == 0 ? "Never left course." : "Off course \(drifts) time\(drifts == 1 ? "" : "s")."))
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                Button { model.dismiss() } label: {
                    Text("Leave the plane").font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 26).padding(.vertical, 10).background(.white, in: Capsule())
                }.buttonStyle(Press()).keyboardShortcut(.defaultAction).padding(.top, 10)
            }
            .padding(28)
            .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.bottom, 60)
        }
    }
}

extension Stage {
    /// Which screen is up, ignoring what's on it, so swiping cards doesn't cross-fade the whole view.
    var kind: Int {
        switch self { case .board: 0; case .hangar: 5; case .choosing: 1; case .pass: 2; case .flying: 3; case .landed: 4 }
    }
}

/// First-run help on the idle screen: connect the Mac's Calendar in one click, or Google Calendar with each click spelled out.
struct CalendarSetup: View {
    @EnvironmentObject var model: AppModel
    @State var google = false
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect your calendar").font(.system(size: 22, weight: .bold))
            if let e = model.feedError { Text(e).font(.system(size: 15, weight: .semibold)).foregroundStyle(.orange) }
            if model.calendarDenied && model.calendarSource == "apple" {
                Text("Wheels Up isn't allowed to read Calendar yet. Turn it on under **Privacy & Security › Calendars**.")
                    .font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                choice("Open Calendar privacy settings", "lock.open.fill") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
            }
            if !google && model.feedError == nil {
                Text("Events with no guests, 20 minutes to 5 hours long, become flights.")
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    choice("Apple Calendar", "calendar") { model.useAppleCalendar() }
                    choice("Google Calendar", "globe") { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { google = true } }
                }
                Button("Not now") { model.skipCalendar() }.buttonStyle(.plain)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            } else {
                step(1, "Press **Open Google Calendar settings** below.")
                step(2, "In the left column, under **Settings for my calendars**, click your calendar's name.")
                step(3, "Scroll down to **Integrate calendar**.")
                step(4, "Next to **Secret address in iCal format**, click the copy button.")
                step(5, "Paste it here and press **Link**.")
                choice("Open Google Calendar settings", "arrow.up.right") {
                    NSWorkspace.shared.open(URL(string: "https://calendar.google.com/calendar/u/0/r/settings")!)
                }
                HStack(spacing: 8) {
                    TextField("Paste the secret address", text: $text).textFieldStyle(.plain).font(.system(size: 15))
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(.white.opacity(0.12), in: Capsule())
                    Button { model.setFeed(text) } label: {
                        Text("Link").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 18).frame(height: 40).background(.white, in: Capsule())
                    }
                    .buttonStyle(Press()).disabled(!text.hasPrefix("https://")).opacity(text.hasPrefix("https://") ? 1 : 0.4)
                }
                Text("Keep that address to yourself: anyone who has it can read your calendar. It is stored only on this Mac.")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                Button("Back") { model.feedError = nil; withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { google = false } }.buttonStyle(.plain)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .foregroundStyle(.white)
    }

    func choice(_ name: String, _ icon: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(name).font(.system(size: 15, weight: .bold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 44)
            .background(.white.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(Press())
    }

    func step(_ n: Int, _ words: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 14, weight: .bold, design: .rounded)).frame(width: 24, height: 24)
                .background(.white.opacity(0.18), in: Circle())
            Text(words).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: choosing where to fly

struct ChooserView: View {
    @EnvironmentObject var model: AppModel
    var draft: Draft
    var picked: Airport
    @State private var shown = false

    var body: some View {
        let options = model.options(for: draft)
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Button { model.back() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).padding(12).glass(in: Circle(), interactive: true)
                }.buttonStyle(Press())
                Spacer()
                SoundMenu(draft: draft)
            }
            .padding(.horizontal, 28).padding(.top, 40)
            Spacer()
            // what, how long, how far, and the ruler that sets the length: one pane of glass so it reads over any ground
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(draft.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    Text("\(Int(draft.minutes.rounded())) min").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Text("\(Int(draft.plane.rangeKm(minutes: draft.minutes)).formatted()) km").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85)).contentTransition(.numericText())
                }
                .foregroundStyle(.white)
                if !draft.fixed {
                    TimeRuler(minutes: draft.minutes) { by in model.stretch(by: by) }
                        .frame(width: 460, height: 56)
                }
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, draft.fixed ? 14 : 10)
            .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .frame(maxWidth: 620)
            Spacer().frame(height: 10)
            Carousel(options: options, picked: picked, from: model.here, plane: draft.plane, shown: shown) { a in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { model.look(at: a) }
            }
            .frame(height: 136)
            Button { model.confirm() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "ticket.fill").font(.system(size: 14)).rotationEffect(.degrees(-12))
                    Text("Print boarding pass").font(.system(size: 15, weight: .semibold))
                    Text(picked.code).font(.system(size: 12, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        .contentTransition(.opacity)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 24).frame(height: 46)
                .background(LinearGradient(colors: [.white, Color(white: 0.88)], startPoint: .top, endPoint: .bottom), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            }
            .buttonStyle(Press()).keyboardShortcut(.defaultAction)
            .padding(.top, 14).padding(.bottom, 24)
        }
        .background(LinearGradient(colors: [.black.opacity(0.25), .clear, .clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
        .onAppear { shown = true }
        .onKeyPress(.rightArrow) { step(1, options); return .handled }
        .onKeyPress(.leftArrow) { step(-1, options); return .handled }
        .focusable().focusEffectDisabled()
    }

    func stepper(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30).glass(in: Circle(), interactive: true)
        }.buttonStyle(Press()).buttonRepeatBehavior(.enabled)
    }

    func step(_ by: Int, _ options: [Airport]) {
        guard let i = options.firstIndex(where: { $0.code == picked.code }) else { return }
        let j = max(0, min(options.count - 1, i + by))
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { model.look(at: options[j]) }
    }
}

/// How long to fly. Swipe or drag the ruler under the pointer and the circle on the map grows and shrinks with it.
struct TimeRuler: View {
    var minutes: Double
    var change: (Double) -> Void
    @State private var pull = 0.0          // travel not yet turned into a five-minute step, in points
    @State private var dragged = 0.0
    @State private var monitor: Any?
    @State private var hovering = false
    let gap = 18.0                         // points per five minutes

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2
            for m in stride(from: 10, through: 240, by: 5) {
                let x = mid + (Double(m) - minutes) / 5 * gap + pull
                guard x > -30, x < size.width + 30 else { continue }
                let major = m % 15 == 0, near = max(0, 1 - abs(x - mid) / (size.width / 2)), here = abs(x - mid) < gap / 2
                let w = major ? 2.0 : 1.5, h = major ? 16.0 : 9.0
                ctx.fill(Path(roundedRect: CGRect(x: x - w / 2, y: 22 - h / 2, width: w, height: h), cornerRadius: w / 2),
                         with: .color(.white.opacity((major ? 0.95 : 0.55) * near * (here ? 0 : 1))))
                if major {
                    let label = m < 60 ? "\(m)" : (m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)")
                    ctx.draw(Text(label).font(.system(size: 13, weight: here ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(here ? 1 : 0.8 * near)), at: CGPoint(x: x, y: 46))
                }
            }
            // where you are on the ruler: a bright bar with a soft glow, like the needle of a tuner
            let needle = Path(roundedRect: CGRect(x: mid - 2, y: 6, width: 4, height: 32), cornerRadius: 2)
            ctx.drawLayer { g in
                g.addFilter(.shadow(color: .white.opacity(0.7), radius: 6))
                g.fill(needle, with: .color(.white))
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { g in travel(g.translation.width - dragged); dragged = g.translation.width }
            .onEnded { _ in dragged = 0; withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pull = 0 } })
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: minutes)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard hovering else { return e }
                if e.phase == .ended || e.phase == .cancelled { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pull = 0 } }
                else { travel(e.scrollingDeltaX != 0 ? e.scrollingDeltaX : e.scrollingDeltaY) }
                return nil
            }
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    /// The ruler follows the hand; every 18 points of travel is five minutes more or less.
    func travel(_ dx: Double) {
        pull += dx
        while pull <= -gap, minutes < 240 { pull += gap; change(5); Feedback.tick() }
        while pull >= gap, minutes > 10 { pull -= gap; change(-5); Feedback.tick() }
        pull = max(-gap, min(gap, pull))
    }
}

/// The places on offer, one card each. The card in the middle is always the chosen destination:
/// drag it, swipe with two fingers, use the arrow keys or click a card, and the map follows.
struct Carousel: View {
    var options: [Airport]
    var picked: Airport
    var from: Airport
    var plane: Airframe
    var shown: Bool
    var choose: (Airport) -> Void
    @State private var pull = 0.0          // live sideways travel of a drag or swipe, in points
    @State private var monitor: Any?
    @State private var hovering = false
    @State private var taken = 0.0         // travel of this drag already turned into card changes
    let step = 204.0                       // card width plus gap

    var index: Int { options.firstIndex { $0.code == picked.code } ?? 0 }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: step - 190) {
                ForEach(Array(options.enumerated()), id: \.element.code) { i, a in
                    card(i, a)
                }
            }
            .offset(x: lead(geo.size.width))
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in if abs(g.translation.width) > 6 || taken != 0 { pull = g.translation.width + taken; pass() } }
                .onEnded { g in
                    // a press that barely moved is a click: take the card under the pointer
                    if taken == 0, abs(g.translation.width) < 12, abs(g.translation.height) < 12 {
                        let j = index + Int(((g.startLocation.x - geo.size.width / 2) / CGFloat(step)).rounded())
                        withAnimation(.easeOut(duration: 0.16)) {
                            pull = 0
                            if options.indices.contains(j), j != index { choose(options[j]) }
                        }
                    } else { taken = 0; settle(toward: pull) }
                })
            .onHover { hovering = $0 }
        }
        // one thing to a screen reader or dictation app, not fourteen cards re-described on every movement
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Destinations. \(picked.city) chosen. Arrow keys change it.")
        .onAppear {
            // two-finger swipes arrive as scroll events: the cards track them, then settle on the nearest one
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                guard hovering, abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || pull != 0 else { return e }
                if e.momentumPhase != [] { return nil }                 // we do our own settling
                if e.phase == .ended || e.phase == .cancelled { settle(toward: pull * 1.6); return nil }
                pull += e.scrollingDeltaX
                pass()
                return nil
            }
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func lead(_ width: CGFloat) -> CGFloat { width / 2 - 95 - CGFloat(index) * CGFloat(step) + CGFloat(pull) }

    func card(_ i: Int, _ a: Airport) -> some View {
        let away: Double = min(1, abs(Double(i - index) + pull / step))
        let wait: Double = 0.04 * Double(abs(i - index))
        return DestinationCard(airport: a, from: from, plane: plane, active: i == index)
            .scaleEffect(1 - 0.12 * away)
            .opacity(shown ? 1 - 0.5 * away : 0)
            .offset(y: shown ? 0 : 60)
            .animation(.spring(response: 0.55, dampingFraction: 0.8).delay(wait), value: shown)
    }

    /// While you hold and drag, each card becomes the choice the moment it passes the middle, with its own tick,
    /// so you can sweep through places without letting go.
    func pass() {
        let by = pull <= -step / 2 ? 1 : (pull >= step / 2 ? -1 : 0), j = index + by
        guard by != 0, options.indices.contains(j) else { return }
        // at once, with nothing to animate: the strip is already where your hand put it
        pull += Double(by) * step
        taken += Double(by) * step
        choose(options[j])
    }

    func settle(toward travel: Double) {
        let j = max(0, min(options.count - 1, index - Int((travel / step).rounded())))
        withAnimation(.easeOut(duration: 0.16)) {
            pull = 0
            if j != index { choose(options[j]) }
        }
    }
}

struct DestinationCard: View {
    var airport: Airport
    var from: Airport
    var plane: Airframe
    var active: Bool
    @ObservedObject var photos = Photos.shared

    var body: some View {
        let km = Geo.distanceKm(from.coordinate, airport.coordinate)
        let mins = Int((km / plane.cruiseKmh * 60).rounded())
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(Color(red: 0.07, green: 0.08, blue: 0.10).opacity(0.86))      // plain: fourteen live blurs made dragging slow
            if let url = photos.urls[airport.code] {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.35))) { phase in
                    if let img = phase.image { img.resizable().scaledToFill().transition(.opacity) }
                }
                .frame(width: 190, height: 124).clipped()
                LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(airport.code).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(airport.city).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Text("\(Int(km).formatted()) km · \(mins >= 60 ? "\(mins / 60) h \(mins % 60) min" : "\(mins) min")")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
            .padding(14)
        }
        .frame(width: 190, height: 124)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(active ? 0.9 : 0.12), lineWidth: active ? 1.5 : 1))
        .task { await photos.load(airport) }
    }
}

/// What to listen to, guessed from the task and changeable with one click.
/// What you hear in the air: one small menu, out of the way.
struct SoundMenu: View {
    @EnvironmentObject var model: AppModel
    var draft: Draft
    @State private var playlist = UserDefaults.standard.string(forKey: "playlist") ?? ""

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Menu {
                ForEach(SoundChoice.allCases.filter { $0 != .spotify || Spotify.installed }) { c in
                    Button { model.pick(c) } label: {
                        if draft.sound == c { Label(c.rawValue, systemImage: "checkmark") } else { Text(c.rawValue) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: draft.sound == .off ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 14))
                    Text(draft.sound.rawValue).font(.system(size: 16, weight: .bold))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).opacity(0.6)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18).frame(height: 44)
                .glass(in: Capsule(), interactive: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            if draft.sound == .spotify {
                TextField("Paste a Spotify playlist link (optional)", text: $playlist)
                    .textFieldStyle(.plain).font(.system(size: 14)).multilineTextAlignment(.trailing)
                    .padding(.horizontal, 14).padding(.vertical, 9).frame(width: 300)
                    .glass(in: Capsule())
                    .onChange(of: playlist) { _, v in UserDefaults.standard.set(v, forKey: "playlist") }
                    .transition(.opacity)
            }
        }
    }
}
