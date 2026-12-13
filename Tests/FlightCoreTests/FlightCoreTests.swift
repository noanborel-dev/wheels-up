import XCTest
@testable import FlightCore

final class FlightCoreTests: XCTestCase {
    let mad = Airports.byCode["MAD"]!
    let jfk = Airports.byCode["JFK"]!

    // Geo
    func testDistanceMadridToNewYorkMatchesPublishedGreatCircle() {
        XCTAssertEqual(Geo.distanceKm(mad.coordinate, jfk.coordinate), 5760, accuracy: 40)
    }

    func testRouteStartsAndEndsAtTheAirports() {
        let a = Geo.point(from: mad.coordinate, to: jfk.coordinate, fraction: 0)
        let b = Geo.point(from: mad.coordinate, to: jfk.coordinate, fraction: 1)
        XCTAssertEqual(a.lat, mad.lat, accuracy: 0.001)
        XCTAssertEqual(b.lon, jfk.lon, accuracy: 0.001)
    }

    func testGreatCircleToNewYorkArcsNorthOfBothAirports() {
        let mid = Geo.point(from: mad.coordinate, to: jfk.coordinate, fraction: 0.5)
        XCTAssertGreaterThan(mid.lat, 44)
    }

    func testHeadingFromMadridToNewYorkIsNorthwest() {
        let h = Geo.bearing(from: mad.coordinate, to: jfk.coordinate)
        XCTAssertEqual(h, 295, accuracy: 6)
    }

    // Planner
    func testOneHourBlockFliesSomewhereAboutAnHourAway() {
        let dest = Planner.destination(from: mad, minutes: 60, avoiding: [])
        let km = Geo.distanceKm(mad.coordinate, dest.coordinate)
        XCTAssertNotEqual(dest.code, "MAD")
        XCTAssertLessThanOrEqual(km, 1035)      // the ring, plus the tenth allowed past it
        XCTAssertGreaterThan(km, 450)
    }

    func testPlannerSkipsRecentlyVisitedAirports() {
        let first = Planner.destination(from: mad, minutes: 60, avoiding: [])
        let second = Planner.destination(from: mad, minutes: 60, avoiding: [first.code])
        XCTAssertNotEqual(first.code, second.code)
    }

    func testLongBlockGoesLongHaul() {
        let dest = Planner.destination(from: mad, minutes: 180, avoiding: [])
        XCTAssertGreaterThan(Geo.distanceKm(mad.coordinate, dest.coordinate), 1800)
    }

    // Profile
    func testCameraStartsLowClimbsToCruiseAndComesBackDown() {
        let p = FlightProfile(distanceKm: 1000, durationSeconds: 3600)
        XCTAssertLessThan(p.cameraDistance(at: 0), 2_000)
        XCTAssertEqual(p.cameraDistance(at: 0.5), 2.4 * 12200, accuracy: 1)
        XCTAssertLessThan(p.cameraDistance(at: 1), 2_000)
        XCTAssertGreaterThan(p.cameraDistance(at: 0.02), p.cameraDistance(at: 0.01))
    }

    func testPhases() {
        let p = FlightProfile(distanceKm: 1000, durationSeconds: 3600)
        XCTAssertEqual(p.phase(at: 0.01), .climb)
        XCTAssertEqual(p.phase(at: 0.5), .cruise)
        XCTAssertEqual(p.phase(at: 0.99), .descent)
    }

    // Focus blocks
    func testSoloEventIsAFocusBlockButMeetingIsNot() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let solo = CalendarBlock(title: "Onboarding flow", start: t, end: t + 3600, allDay: false, guests: 0)
        let meeting = CalendarBlock(title: "Sync", start: t, end: t + 3600, allDay: false, guests: 3)
        let marked = CalendarBlock(title: "Focus: pairing", start: t, end: t + 3600, allDay: false, guests: 1)
        let holiday = CalendarBlock(title: "Holiday", start: t, end: t + 86400, allDay: true, guests: 0)
        let blip = CalendarBlock(title: "Call mum", start: t, end: t + 600, allDay: false, guests: 0)
        XCTAssertTrue(solo.isFocusBlock)
        XCTAssertFalse(meeting.isFocusBlock)
        XCTAssertTrue(marked.isFocusBlock)
        XCTAssertFalse(holiday.isFocusBlock)
        XCTAssertFalse(blip.isFocusBlock)
    }
}

final class PickerAndCalendarTests: XCTestCase {
    func testDestinationsAreSortedByHowWellTheyFitTheBlock() {
        let mad = Airports.byCode["MAD"]!
        let list = Planner.destinations(from: mad, minutes: 60, limit: 8)
        XCTAssertGreaterThanOrEqual(list.count, 8)      // everything that fits is offered, never fewer than asked
        XCTAssertFalse(list.contains(mad))
        // the major airports come first, the one whose distance fits the block most closely leading
        let reach = Airframe.all[1].rangeKm(minutes: 60)
        let majors = list.prefix { $0.big }.map { abs(reach - Geo.distanceKm(mad.coordinate, $0.coordinate)) }
        XCTAssertEqual(majors, majors.sorted())
    }

    func window(_ day: String) -> DateInterval {
        let f = ISO8601DateFormatter()
        let start = f.date(from: "\(day)T00:00:00Z")!
        return DateInterval(start: start, duration: 86400)
    }

    let ics = """
    BEGIN:VCALENDAR
    BEGIN:VEVENT
    UID:a
    DTSTART:20261210T130000Z
    DTEND:20261210T140000Z
    SUMMARY:Write the pitch\\, v2
    END:VEVENT
    BEGIN:VEVENT
    UID:b
    DTSTART;TZID=Europe/Madrid:20261210T160000
    DTEND;TZID=Europe/Madrid:20261210T170000
    SUMMARY:Team sync
    ATTENDEE;CN=Me:mailto:me@example.com
    ATTENDEE;CN=Ana:mailto:ana@example.com
    ATTENDEE;CN=A very long name that makes the line fold onto
      the next one:mailto:long@example.com
    END:VEVENT
    BEGIN:VEVENT
    UID:c
    DTSTART;VALUE=DATE:20261210
    DTEND;VALUE=DATE:20261211
    SUMMARY:Birthday
    END:VEVENT
    BEGIN:VEVENT
    UID:d
    DTSTART:20261201T090000Z
    DTEND:20261201T103000Z
    RRULE:FREQ=WEEKLY;BYDAY=TU,TH
    EXDATE:20261217T090000Z
    SUMMARY:Deep work
    END:VEVENT
    BEGIN:VEVENT
    UID:e
    DTSTART:20261210T180000Z
    DTEND:20261210T190000Z
    STATUS:CANCELLED
    SUMMARY:Dropped
    END:VEVENT
    END:VCALENDAR
    """.replacingOccurrences(of: "\n    ", with: "\n")

    func testReadsPlainEventsWithTimesTitlesAndGuests() {
        let blocks = ICS.blocks(from: ics, in: window("2026-12-10"))
        let pitch = blocks.first { $0.title == "Write the pitch, v2" }!
        XCTAssertEqual(pitch.minutes, 60)
        XCTAssertEqual(pitch.guests, 0)
        let sync = blocks.first { $0.title == "Team sync" }!
        XCTAssertEqual(sync.guests, 2)                       // three attendees, one of them is me
        XCTAssertEqual(sync.start, ISO8601DateFormatter().date(from: "2026-12-10T15:00:00Z"))   // Madrid is UTC+1 in December
        XCTAssertTrue(blocks.first { $0.title == "Birthday" }!.allDay)
        XCTAssertNil(blocks.first { $0.title == "Dropped" })
    }

    func testWeeklyRepeatLandsOnItsDaysAndSkipsExceptions() {
        let thursday = ICS.blocks(from: ics, in: window("2026-12-10")).filter { $0.title == "Deep work" }
        XCTAssertEqual(thursday.count, 1)
        XCTAssertEqual(thursday.first?.start, ISO8601DateFormatter().date(from: "2026-12-10T09:00:00Z"))
        XCTAssertTrue(ICS.blocks(from: ics, in: window("2026-12-11")).filter { $0.title == "Deep work" }.isEmpty)   // a Friday
        XCTAssertTrue(ICS.blocks(from: ics, in: window("2026-12-17")).filter { $0.title == "Deep work" }.isEmpty)   // excluded
    }
}

final class SoundTests: XCTestCase {
    func testGuessesRainForMakingThingsAndCabinForTheRest() {
        XCTAssertEqual(SoundChoice.guess(for: "Write launch post"), .rain)
        XCTAssertEqual(SoundChoice.guess(for: "Design the onboarding"), .rain)
        XCTAssertEqual(SoundChoice.guess(for: "Fix sync bug"), .cabin)
    }

    func roughness(_ kind: NoiseGen.Kind) -> (peak: Double, step: Double, level: Double) {
        var g = NoiseGen(kind), last = 0.0, peak = 0.0, step = 0.0, level = 0.0
        for _ in 0..<88_200 {
            let s = g.next()
            peak = max(peak, abs(s)); step += abs(s - last); level += abs(s); last = s
        }
        return (peak, step / 88_200, level / 88_200)
    }

    func testNoiseStaysInRangeIsAudibleAndCabinIsDeeperThanRain() {
        let cabin = roughness(.cabin), rain = roughness(.rain)
        XCTAssertLessThanOrEqual(cabin.peak, 1); XCTAssertLessThanOrEqual(rain.peak, 1)
        XCTAssertGreaterThan(cabin.level, 0.02); XCTAssertGreaterThan(rain.level, 0.02)
        // deeper sound moves less from one sample to the next, relative to how loud it is
        XCTAssertLessThan(cabin.step / cabin.level, rain.step / rain.level)
    }
}

final class AirframeTests: XCTestCase {
    let mad = Airports.byCode["MAD"]!
    let concorde = Airframe.named("concorde"), pc12 = Airframe.named("pc12"), b787 = Airframe.named("b787")

    func testPointAtBearingAndDistanceLandsThatFarAway() {
        let p = Geo.destination(from: mad.coordinate, bearing: 90, km: 500)
        XCTAssertEqual(Geo.distanceKm(mad.coordinate, p), 500, accuracy: 1)
        XCTAssertGreaterThan(p.lon, mad.lon)
        XCTAssertEqual(Geo.destination(from: mad.coordinate, bearing: 0, km: 111.2).lat, mad.lat + 1, accuracy: 0.01)
    }

    func testFasterPlaneReachesFurtherInTheSameBlock() {
        XCTAssertEqual(pc12.rangeKm(minutes: 60), 530, accuracy: 1)
        XCTAssertEqual(concorde.rangeKm(minutes: 30), 1075, accuracy: 1)
    }

    func testEveryOfferedDestinationIsInsideThePlanesRing() {
        for plane in Airframe.all {
            let offers = Planner.destinations(from: mad, minutes: 60, plane: plane, limit: 12)
            XCTAssertGreaterThanOrEqual(offers.count, 3, plane.name)
            for a in offers {
                // a little past the ring is fine: up to 15% further, or five minutes of flying
                XCTAssertLessThanOrEqual(Geo.distanceKm(mad.coordinate, a.coordinate), plane.rangeKm(minutes: 60) * 1.15 + 1, "\(plane.name) to \(a.code)")
                XCTAssertNotEqual(a.code, "MAD")
            }
        }
    }

    func testAPlaceJustPastTheRingIsStillOffered() {
        // 43 minutes of Concorde from Fuerteventura reaches 1,558 km; Madrid is about 1,640 km, five percent further
        let fue = Airports.byCode["FUE"]!
        let km = Geo.distanceKm(fue.coordinate, mad.coordinate), reach = concorde.rangeKm(minutes: 43)
        XCTAssertGreaterThan(km, reach)
        XCTAssertLessThan(km, reach * 1.1)
        XCTAssertTrue(Planner.destinations(from: fue, minutes: 43, plane: concorde, limit: 14).contains(mad))
        // but not a place far beyond it
        let lhr = Airports.byCode["LHR"]!
        XCTAssertFalse(Planner.destinations(from: fue, minutes: 43, plane: concorde, limit: 40).contains(lhr))
    }

    func testEveryAirportWithinFiveMinutesOrFifteenPercentIsOffered() {
        // 50 minutes of Concorde from Fuerteventura: Madrid is a 45-minute flight, so it must be on offer,
        // and so must every other airport whose flight time is within 15% (7.5 min) of the block
        let fue = Airports.byCode["FUE"]!, reach = concorde.rangeKm(minutes: 50)
        let offers = Planner.destinations(from: fue, minutes: 50, plane: concorde, limit: 14)
        XCTAssertTrue(offers.contains(mad))
        for a in Airports.all where a.code != "FUE" {
            let km = Geo.distanceKm(fue.coordinate, a.coordinate)
            if abs(km - reach) <= reach * 0.15 { XCTAssertTrue(offers.contains(a), a.code) }
        }
        // on a short block the band is five minutes either side, not 15%
        XCTAssertEqual(Planner.slack(minutes: 20), 0.25, accuracy: 0.001)
        XCTAssertEqual(Planner.slack(minutes: 60), 0.15, accuracy: 0.001)
    }

    func testConcordeIsOfferedPlacesThePC12CannotReach() {
        let far = Planner.destinations(from: mad, minutes: 60, plane: concorde, limit: 12)
        XCTAssertGreaterThan(Geo.distanceKm(mad.coordinate, far[0].coordinate), pc12.rangeKm(minutes: 60))
    }

    func testMajorAirportsComeFirst() {
        XCTAssertTrue(Planner.destinations(from: mad, minutes: 90, plane: b787, limit: 12)[0].big)
    }

    func testTinyRingStillOffersTheNearestAirport() {
        let offers = Planner.destinations(from: mad, minutes: 2, plane: pc12, limit: 12)
        XCTAssertFalse(offers.isEmpty)
    }

    func testAltitudeAndSpeedRiseToCruiseAndTheFlightAveragesItsGroundSpeed() {
        let p = FlightProfile(distanceKm: 900, durationSeconds: 3600, plane: b787)
        XCTAssertEqual(p.altitudeM(at: 0), 0, accuracy: 1)
        XCTAssertEqual(p.cameraDistance(at: 0), 150, accuracy: 1)
        XCTAssertEqual(p.altitudeM(at: 0.5), 12200, accuracy: 1)
        XCTAssertLessThan(p.speedKmh(at: 0), 150)
        let mean = (0..<1000).map { p.speedKmh(at: (Double($0) + 0.5) / 1000) }.reduce(0, +) / 1000
        XCTAssertEqual(mean, 900, accuracy: 5)
        XCTAssertEqual(p.covered(at: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(p.covered(at: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(p.covered(at: 0.5), 0.5, accuracy: 0.01)
        XCTAssertLessThan(p.covered(at: 0.02), 0.01)
    }

    func testShadowIsSmallerAtCruiseThanOnTheRunway() {
        let p = FlightProfile(distanceKm: 900, durationSeconds: 3600, plane: b787)
        XCTAssertLessThan(p.lift01(at: 0), 0.01)
        XCTAssertGreaterThan(p.lift01(at: 0.5), 0.99)
    }
}

final class RouteTests: XCTestCase {
    let mad = Airports.byCode["MAD"]!, nap = Airports.byCode["NAP"]!, opo = Airports.byCode["OPO"]!

    func runwayHeading(_ a: Airport) -> Double { Geo.bearing(from: a.runway[0], to: a.runway[1]) }
    func aligned(_ h: Double, with runway: Double) -> Bool {
        min(Route.turn(from: h, to: runway).magnitude, Route.turn(from: h, to: runway + 180).magnitude) < 1.5
    }

    func testTakeoffRollStartsOnARunwayEndAndFollowsTheRunway() {
        let r = Route(from: mad, to: nap)
        XCTAssertLessThan(min(Geo.distanceKm(r.point(at: 0), mad.runway[0]), Geo.distanceKm(r.point(at: 0), mad.runway[1])), 0.05)
        XCTAssertTrue(aligned(r.heading(at: 0), with: runwayHeading(mad)))
        XCTAssertTrue(aligned(r.heading(at: 3 / r.lengthKm), with: runwayHeading(mad)))
    }

    func testLandingIsLinedUpWithTheArrivalRunwayAndStopsAtItsEnd() {
        let r = Route(from: mad, to: nap)
        XCTAssertLessThan(min(Geo.distanceKm(r.point(at: 1), nap.runway[0]), Geo.distanceKm(r.point(at: 1), nap.runway[1])), 0.05)
        XCTAssertTrue(aligned(r.heading(at: 1 - 5 / r.lengthKm), with: runwayHeading(nap)))
    }

    func testMidFlightPointsAtTheDestination() {
        let r = Route(from: mad, to: nap)
        let here = r.point(at: 0.5)
        XCTAssertLessThan(Route.turn(from: r.heading(at: 0.5), to: Geo.bearing(from: here, to: nap.coordinate)).magnitude, 6)
    }

    func testRouteIsOnlyALittleLongerThanTheStraightLine() {
        for dest in [nap, opo] {
            let r = Route(from: mad, to: dest), direct = Geo.distanceKm(mad.coordinate, dest.coordinate)
            XCTAssertGreaterThan(r.lengthKm, direct - 10)
            XCTAssertLessThan(r.lengthKm, direct + 120)
        }
    }

    func testHeadingSwingsSmoothlyThroughTheDepartureTurn() {
        // sampled every 25 m, as the camera does: no step may be more than a fraction of a degree
        let r = Route(from: mad, to: opo)
        var last = r.heading(at: 0), biggest = 0.0
        for i in 1...4000 {
            let h = r.heading(at: Double(i) * 0.025 / r.lengthKm)
            biggest = max(biggest, Route.turn(from: last, to: h).magnitude)
            last = h
        }
        XCTAssertLessThan(biggest, 0.14)
    }

    func testAShortHopNeverTurnsSharplyOrSnapsIntoABank() {
        // Naples to Salerno is 46 km: the whole flight is turning. Sampled every 50 m.
        let r = Route(from: nap, to: Airports.byCode["QSR"]!)
        XCTAssertLessThan(r.lengthKm, 140)
        var last = r.heading(at: 0), lastStep = 0.0, sharpest = 0.0, snappiest = 0.0
        for i in 1...Int(r.lengthKm / 0.05) {
            let h = r.heading(at: Double(i) * 0.05 / r.lengthKm), turn = Route.turn(from: last, to: h)
            sharpest = max(sharpest, turn.magnitude)
            snappiest = max(snappiest, (turn - lastStep).magnitude)
            last = h; lastStep = turn
        }
        XCTAssertLessThan(sharpest, 0.8)        // under 16 degrees per km
        XCTAssertLessThan(snappiest, 0.2)      // the rate of turn itself changes gradually
        XCTAssertLessThan(Geo.distanceKm(r.point(at: 1), Airports.byCode["QSR"]!.coordinate), 4)
    }

    func testEveryPointAndHeadingAlongTheWayIsARealNumber() {
        for dest in ["FSC", "QSR", "OPO", "JFK"] {
            let r = Route(from: nap, to: Airports.byCode[dest]!)
            for i in 0...20_000 {
                let f = Double(i) / 20_000, c = r.point(at: f), h = r.heading(at: f)
                XCTAssertTrue(c.lat.isFinite && c.lon.isFinite && h.isFinite, "\(dest) at \(f)")
                if !(c.lat.isFinite && c.lon.isFinite && h.isFinite) { return }
            }
        }
    }

    func testNoSuddenTurnsAnywhere() {
        let r = Route(from: mad, to: opo)
        var last = r.heading(at: 0)
        for i in 1...2000 {
            let h = r.heading(at: Double(i) / 2000)
            XCTAssertLessThan(Route.turn(from: last, to: h).magnitude, 8, "at \(i)")
            last = h
        }
    }
}

final class LiftoffTests: XCTestCase {
    let p = FlightProfile(distanceKm: 900, durationSeconds: 3600, plane: Airframe.named("b787"))   // climb is the first seven minutes

    func testWheelsStayDownDuringTheRollThenTheShadowPeelsAwayFast() {
        XCTAssertEqual(p.air(at: 0.002), 0, accuracy: 0.0001)
        XCTAssertGreaterThan(p.air(at: 0.009), 0.08)     // 10 s after liftoff on a seven-minute climb
        XCTAssertEqual(p.air(at: 0.5), 1, accuracy: 0.0001)
    }

    func testNoseRotatesUpAtLiftoffAndIsLevelAtCruise() {
        XCTAssertEqual(p.noseUp(at: 0.001), 0, accuracy: 0.5)
        XCTAssertGreaterThan(p.noseUp(at: 0.008), 10)
        XCTAssertEqual(p.noseUp(at: 0.5), 0, accuracy: 0.1)
    }

    func testLiftoffHappensAtAboutAThirdOfCruiseSpeedAfterAcceleratingFromAStandstill() {
        let cruise = p.speedKmh(at: 0.5)
        XCTAssertLessThan(p.speedKmh(at: 0), cruise * 0.05)
        XCTAssertEqual(p.speedKmh(at: 16 / 3600.0), cruise * 0.31, accuracy: cruise * 0.02)
        XCTAssertTrue(p.onGround(at: 0.004))
        XCTAssertFalse(p.onGround(at: 0.006))
    }

    func testPlaneIsDrawnToScaleBigOnTheRunwayAndTinyAtCruise() {
        XCTAssertEqual(p.planeShare(at: 0), 63 / (0.40 * 150), accuracy: 0.001)     // about a quarter of the window
        XCTAssertLessThan(p.planeShare(at: 0.5), 0.01)
    }

    func testAltitudeReadsZeroOnTheRunwayAndStaysLowWhileTheCameraIsLow() {
        XCTAssertEqual(p.altitudeM(at: 0.003), 0)
        XCTAssertLessThan(p.altitudeM(at: 0.012), 2500)
        XCTAssertEqual(p.altitudeM(at: 0.5), 12200, accuracy: 1)
    }

    func testCameraStartsCloseAndOpensAheadOfTheSpeed() {
        XCTAssertEqual(p.cameraDistance(at: 0), 150, accuracy: 0.01)
        XCTAssertLessThan(p.cameraDistance(at: 3 / 3600.0), 165)                  // no lurch as the roll begins
        // by the time the plane is fast the view shows at least 3 s of travel, so the map keeps up
        for sec in stride(from: 16, through: 60, by: 4) {
            let h = Double(sec) / 3600
            XCTAssertGreaterThan(p.cameraDistance(at: h), p.speedKmh(at: h) / 3.6 * 3, "at \(sec) s")
        }
        XCTAssertEqual(p.altitudeM(at: 16.2 / 3600), 0, accuracy: 5)                    // just airborne
        XCTAssertGreaterThan(p.heightInLengths(at: 0.009), 0.3)
        XCTAssertLessThan(p.heightInLengths(at: 0.009), 5)
    }

    func testClimbIsStrongestEarlyAndTapersTowardCruise() {
        // 90-minute Gulfstream flight: seven-minute climb to 12,500 m
        let f = FlightProfile(distanceKm: 1100, durationSeconds: 5400, plane: Airframe.named("g550"))
        func alt(_ s: Double) -> Double { f.altitudeM(at: s / 5400) }
        XCTAssertGreaterThan(alt(16 + 25), 400)              // clearly climbing within half a minute
        XCTAssertLessThan(alt(16 + 25), 700)
        XCTAssertGreaterThan(alt(16 + 60), 800)              // a minute in, well clear of the ground, not stuck at 600 m
        XCTAssertGreaterThan(alt(16 + 120), 3500)
        // each later minute gains less than the second and third did
        let m2 = alt(136) - alt(76), m3 = alt(196) - alt(136), m5 = alt(316) - alt(256), m6 = alt(376) - alt(316)
        XCTAssertGreaterThan(min(m2, m3), m5)
        XCTAssertGreaterThan(m5, m6)
        XCTAssertEqual(alt(900), 12500, accuracy: 1)
        for s in stride(from: 16.0, through: 420, by: 5) { XCTAssertGreaterThanOrEqual(alt(s + 5), alt(s)) }
    }

    func testTheViewOnlyEverDrawsBackOnTheWayUp() {
        let f = FlightProfile(distanceKm: 1100, durationSeconds: 5400, plane: Airframe.named("g550"))
        var last = 0.0, line = ""
        for s in stride(from: 0.0, through: 480, by: 2) {
            let d = f.cameraDistance(at: s / 5400)
            XCTAssertGreaterThanOrEqual(d, last - 0.5, "at \(s) s")
            last = d
            if Int(s) % 60 == 0 { line += "\(Int(s))s alt \(Int(f.altitudeM(at: s / 5400))) view \(Int(d)) | " }
        }
        print("CLIMB " + line)
    }

    func testTheGroundLooksAsFarAwayAsTheHeightSays() {
        // through the first climb the view is always from further than the height shown, so 1 km up never looks like the ground
        for sec in stride(from: 20, through: 240, by: 10) {
            let h = Double(sec) / 3600
            XCTAssertGreaterThan(p.cameraDistance(at: h), 1.3 * p.altitudeM(at: h), "at \(sec) s")
        }
    }

    func testTheFastestPlaneNeverOutrunsTheMapOrFliesFastAndLow() {
        // Concorde, 90 minutes: from a minute and a half after takeoff the view holds over 3 s of travel,
        // and it is never above 1,000 km/h while under 2,000 m.
        let c = FlightProfile(distanceKm: 2900, durationSeconds: 5400, plane: Airframe.all.first { $0.name == "Concorde" }!)
        for sec in stride(from: 90, through: 2700, by: 10) {
            let p = Double(sec) / 5400, v = c.speedKmh(at: p) / 3.6
            XCTAssertGreaterThan(c.cameraDistance(at: p) / v, 3, "second \(sec)")
            if c.altitudeM(at: p) < 2000 { XCTAssertLessThan(c.speedKmh(at: p), 1000, "second \(sec)") }
        }
    }

    func testSpeedBuildsFromStandstillInOnePushWithNoStallOrKickAtLiftoff() {
        // second by second through the first minute: always faster, and the gain per second never changes abruptly
        XCTAssertLessThan(p.speedKmh(at: 0), 1)
        var last = 0.0, lastGain = p.speedKmh(at: 1 / 3600.0), kick = 0.0
        for sec in 1...60 {
            let v = p.speedKmh(at: Double(sec) / 3600), gain = v - last
            XCTAssertGreaterThan(gain, 0, "second \(sec)")
            if sec > 1 { kick = max(kick, abs(gain - lastGain) / lastGain) }
            last = v; lastGain = gain
        }
        XCTAssertLessThan(kick, 0.15)
        XCTAssertGreaterThan(p.speedKmh(at: 16 / 3600.0), 200)     // airborne speed by the end of the roll
    }

    func testNoseDipsOnTheWayDownAndFlaresAtTouchdown() {
        XCTAssertLessThan(p.noseUp(at: 1 - 0.05), 0)
        XCTAssertGreaterThan(p.noseUp(at: 1 - 17 / 3600.0), 5)      // flared, a second before the wheels touch
        XCTAssertEqual(p.noseUp(at: 1), 0, accuracy: 0.1)
    }

    func testOnTheGroundThePlaneSitsLevelWithTheGround() {
        // taking off: level until the last moments of the roll (liftoff is at 22 s)
        for sec in 0...14 { XCTAssertEqual(p.noseUp(at: Double(sec) / 3600), 0, accuracy: 0.01, "roll second \(sec)") }
        // landing: the nose is back down within three seconds of touching, and stays down to the stop
        for sec in 0...12 { XCTAssertEqual(p.noseUp(at: 1 - Double(sec) / 3600), 0, accuracy: 0.01, "\(sec) s before the stop") }
    }

    func testTheViewHoldsItsAngleThroughTheRollAndOpensGently() {
        // the tilt never changes on the runway, and stays put for half a minute after liftoff
        for sec in 0...16 { XCTAssertEqual(p.pitch(at: Double(sec) / 3600), 56, accuracy: 0.01) }   // tilted back, looking ahead
        XCTAssertEqual(p.pitch(at: 50 / 3600.0), 56, accuracy: 2.5)
        // and the pull-back is gradual from the first second: never more than 7% further away from one second to the next
        // (4% from the view opening on its own, the rest from the plane really gaining height)
        var last = p.cameraDistance(at: 0)
        for sec in 1...120 {
            let d = p.cameraDistance(at: Double(sec) / 3600)
            XCTAssertLessThan(d / last, 1.07, "second \(sec)")
            last = d
        }
    }

    func testTheLogbookAddsUpDistanceTimeAndPlaces() {
        let t = Logbook.totals([LoggedFlight(from: "MAD", to: "OPO", minutes: 65), LoggedFlight(from: "OPO", to: "MAD", minutes: 60),
                                LoggedFlight(from: "MAD", to: "???", minutes: 25)])
        XCTAssertEqual(t.flights, 3)
        XCTAssertEqual(t.minutes, 150)
        XCTAssertEqual(t.airports, 2)
        XCTAssertEqual(t.km, 874, accuracy: 12)      // Madrid to Porto is 437 km, flown both ways
        XCTAssertEqual(t.legs.count, 1)              // the same pair is drawn once
    }

    func testTakeoffIsSeenFromTheSideAndTheViewComesBackBehind() {
        XCTAssertEqual(Logbook.sideView(lift: 0), 38, accuracy: 0.01)
        XCTAssertEqual(Logbook.sideView(lift: 1), 0, accuracy: 0.01)
        XCTAssertGreaterThan(Logbook.sideView(lift: 0.3), Logbook.sideView(lift: 0.7))
    }
}
