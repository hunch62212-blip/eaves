import Foundation

/// `DynoNotch --check` runs these and exits.
func runChecks() {
    func ok(_ c: Bool, _ what: String) { if !c { print("FAILED: \(what)"); exit(1) } }
    ok(meetingLink([nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=a thanks"])?.host == "us02web.zoom.us", "finds zoom in notes")
    ok(meetingLink(["https://meet.google.com/abc-defg-hij"]) != nil, "finds meet")
    ok(meetingLink(["https://example.com/zoom.us", "http://zoom.us/j/1", "https://evilzoom.us/j/1"]) == nil, "ignores other sites")
    ok(batteryFlash(nil, (50, true)) == nil, "quiet at launch")
    ok(batteryFlash((50, false), (50, true))?.icon == "bolt.fill", "plugged in")
    ok(batteryFlash((21, false), (20, false)) != nil, "low battery")
    ok(batteryFlash((20, false), (19, false)) == nil, "says low only once")
    ok(batteryFlash((19, true), (20, true)) == nil, "quiet while charging")
    let t0 = Date()
    ok(Track(playing: true, pos: 10, length: 60, at: t0).position(t0.addingTimeInterval(5)) == 15, "song moves")
    ok(Track(playing: false, pos: 10, length: 60, at: t0).position(t0.addingTimeInterval(5)) == 10, "paused song stays")
    ok(Track(playing: true, pos: 58, length: 60, at: t0).position(t0.addingTimeInterval(9)) == 60, "stops at the end")
    print("ok")
}
