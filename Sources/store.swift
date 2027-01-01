import AppKit
import AVFoundation
import CoreAudio
import EventKit
import IOKit.ps
import IOKit.pwr_mgt

struct Track: Equatable {
    var app = "", title = "", artist = "", playing = false, artURL = ""
    var pos = 0.0, length = 0.0, at = Date()
    /// where the song is now, between two looks at the player
    func position(_ now: Date) -> Double { min(length, max(0, pos + (playing ? now.timeIntervalSince(at) : 0))) }
}

struct Usage { var label = ""; var tokens = 0; var replies = 0 }

struct Item: Identifiable {
    let id = UUID(); let title: String; let detail: String
    var start: Date?, join: URL?, reminder: String?
}

/// a short message beside the notch
struct Flash: Equatable { let icon: String, text: String }

struct Speaker: Identifiable { let id: AudioDeviceID; let name: String }

/// The meeting link in an event, wherever the calendar put it. Only known meeting sites, only https.
func meetingLink(_ texts: [String?]) -> URL? {
    let sites = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com"]
    guard let find = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    for t in texts.compactMap({ $0 }) {
        for m in find.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            if let u = m.url, u.scheme == "https", let h = u.host?.lowercased(), sites.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return u }
        }
    }
    return nil
}

/// What to say when the power changes. nil = nothing worth interrupting for.
func batteryFlash(_ old: (pct: Int, charging: Bool)?, _ new: (pct: Int, charging: Bool)) -> Flash? {
    guard let old else { return nil }
    if new.charging != old.charging { return Flash(icon: new.charging ? "bolt.fill" : "battery.75percent", text: "\(new.pct)%") }
    if !new.charging, [20, 10, 5].contains(where: { old.pct > $0 && new.pct <= $0 }) { return Flash(icon: "battery.25percent", text: "\(new.pct)%") }
    return nil
}

final class Store: ObservableObject {
    let defaults = UserDefaults.standard
    var visible = false
    var onTimerDone: () -> Void = {}

    @Published var track: Track?
    @Published var art: NSImage?
    @Published var musicBlocked = false
    @Published var shelf: [URL] = []
    @Published var clips: [String] = []
    @Published var pins: [String] = []
    @Published var note = "" { didSet { if !demo { defaults.set(note, forKey: "note") } } }
    @Published var apps: [URL] = []
    @Published var total = 25 * 60
    @Published var left = 25 * 60
    @Published var running = false
    @Published var sessions = 0
    @Published var awake: String?
    @Published var battery: (pct: Int, charging: Bool)?
    @Published var cpu = 0
    @Published var mem = 0
    @Published var volume: Float = 0
    @Published var flash: Flash?
    @Published var speakers: [Speaker] = []
    @Published var speaker: AudioDeviceID = 0
    @Published var scrub: Double?
    @Published var clipQuery = ""
    @Published var soon: Item?
    @Published var micMuted = false
    @Published var micStuck = false
    @Published var events: [Item] = []
    @Published var reminders: [Item] = []
    @Published var newReminder = ""
    @Published var agendaMessage: String?
    @Published var usage: [Usage] = []
    @Published var pickedColor: String?

    var hasLive: Bool { running || flash != nil || soon != nil || track?.playing == true }

    private var timers: [Timer] = []
    private var lastChange = NSPasteboard.general.changeCount
    private var endsAt: Date?
    private var awakeID: IOPMAssertionID = 0
    private var awakeUntil: Date?
    private var cpuPrev: (busy: Double, all: Double) = (0, 0)
    private var flashOff: DispatchWorkItem?
    private var scanning = false
    private var scanned = Date.distantPast
    private var polling = false
    private var oldMicVolume: Float32 = 1
    private let events_ = EKEventStore()

    init() {
        if demo { loadDemo(); return }
        shelf = (defaults.stringArray(forKey: "shelf") ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        apps = (defaults.stringArray(forKey: "apps") ?? ["/System/Applications/Notes.app",
                "/System/Applications/Calculator.app", "/System/Applications/Utilities/Terminal.app",
                "/System/Applications/System Settings.app"]).map { URL(fileURLWithPath: $0) }
        pins = defaults.stringArray(forKey: "pins") ?? []
        note = defaults.string(forKey: "note") ?? ""
        if defaults.string(forKey: "sessionDay") == today { sessions = defaults.integer(forKey: "sessions") }
    }

    func start() {
        if demo { return }
        volume = readVolume() ?? 0
        micMuted = readMicMuted()
        every(0.5) { [weak self] in self?.tick() }
        every(3) { [weak self] in
            guard let s = self, s.visible else { return }
            s.pollMusic(); s.stats()
        }
        every(5) { [weak self] in self?.readBattery() }
        every(30) { [weak self] in self?.loadAgenda(ask: false) }
        readBattery(); loadAgenda(ask: false)
        let c = DistributedNotificationCenter.default()
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            c.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.pollMusic() }
        }
        pollMusic()
    }

    private var today: String { Date().formatted(.iso8601.year().month().day()) }

    func show(_ f: Flash, for seconds: Double = 1.6) {
        flash = f
        flashOff?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashOff = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func every(_ s: Double, _ f: @escaping () -> Void) {
        let t = Timer(timeInterval: s, repeats: true) { _ in f() }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    func refresh() {
        if demo { return }
        pollMusic(); stats(); micMuted = readMicMuted(); loadAgenda(ask: false); loadSpeakers()
        shelf = shelf.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func tick() {
        // clipboard
        let pb = NSPasteboard.general
        if pb.changeCount != lastChange {
            lastChange = pb.changeCount
            let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                          "org.nspasteboard.AutoGeneratedType"]
            if !(pb.types ?? []).contains(where: { secret.contains($0.rawValue) }),
               let s = pb.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               s.count < 100_000 {
                clips.removeAll { $0 == s }
                clips.insert(s, at: 0)
                if clips.count > 40 { clips.removeLast() }
            }
        }
        // timer
        if running, let end = endsAt {
            left = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
            if left == 0 {
                running = false; left = total
                sessions = (defaults.string(forKey: "sessionDay") == today ? sessions : 0) + 1
                defaults.set(sessions, forKey: "sessions"); defaults.set(today, forKey: "sessionDay")
                NSSound(named: "Glass")?.play()
                onTimerDone()
            }
        }
        if let u = awakeUntil, u < Date() { keepAwake(nil) }
        // volume pop-out
        if let v = readVolume(), abs(v - volume) > 0.005 {
            volume = v
            show(Flash(icon: v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", text: "\(Int(v * 100 + 0.5))%"))
        }
    }

    // MARK: music (Music and Spotify, through AppleScript)

    private func script(_ source: String, _ done: @escaping (String?, Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", source]
            p.standardOutput = out; p.standardError = err
            guard (try? p.run()) != nil else { return DispatchQueue.main.async { done(nil, false) } }
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
            let s = p.terminationStatus == 0 ? String(data: o, encoding: .utf8) : nil
            DispatchQueue.main.async { done(s, e.contains("-1743")) }
        }
    }

    private var players: [String] {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        return [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")].filter { ids.contains($0.0) }.map { $0.1 }
    }

    func pollMusic() {
        let list = players
        if demo || polling { return }
        if list.isEmpty { track = nil; art = nil; return }
        polling = true
        var found: [Track] = []
        var denied = false
        let group = DispatchGroup()
        for name in list {
            group.enter()
            let art = name == "Spotify" ? "artwork url of current track" : "\"\""
            let ms = name == "Spotify" ? " / 1000" : ""
            script("""
            if application "\(name)" is not running then return ""
            tell application "\(name)"
              if player state is stopped then return ""
              set p to 0
              set d to 0
              try
                set p to (player position) as integer
                set d to ((duration of current track)\(ms)) as integer
              end try
              return (name of current track) & linefeed & (artist of current track) & linefeed & (player state as text) & linefeed & \(art) & linefeed & p & linefeed & d
            end tell
            """) { out, no in
                denied = denied || no
                let l = (out ?? "").components(separatedBy: "\n")
                if l.count >= 3, !l[0].isEmpty {
                    found.append(Track(app: name, title: l[0], artist: l[1], playing: l[2] == "playing",
                                       artURL: l.count > 3 ? l[3] : "",
                                       pos: l.count > 4 ? Double(l[4]) ?? 0 : 0, length: l.count > 5 ? Double(l[5]) ?? 0 : 0))
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [self] in
            polling = false
            musicBlocked = denied
            let t = found.first { $0.playing } ?? found.first
            if t?.artURL != track?.artURL || t?.title != track?.title { loadArt(t) }
            track = t
        }
    }

    private func loadArt(_ t: Track?) {
        art = nil
        guard let t, let url = URL(string: t.artURL), url.scheme == "https" else { return }
        URLSession.shared.dataTask(with: url) { [weak self] d, _, _ in
            let img = d.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async { if self?.track?.artURL == t.artURL { self?.art = img } }
        }.resume()
    }

    func control(_ cmd: String) {
        guard let app = track?.app else { return }
        script("if application \"\(app)\" is running then tell application \"\(app)\" to \(cmd)") { [weak self] _, _ in self?.pollMusic() }
    }

    func seek(_ seconds: Double) {
        track?.pos = seconds; track?.at = Date()
        control("set player position to \(Int(seconds))")
    }

    // MARK: shelf and launcher

    func addToShelf(_ urls: [URL]) {
        for u in urls where !shelf.contains(u) { shelf.append(u) }
        saveShelf()
    }
    func removeFromShelf(_ u: URL) { shelf.removeAll { $0 == u }; saveShelf() }
    func clearShelf() { shelf = []; saveShelf() }
    private func saveShelf() { defaults.set(shelf.map(\.path), forKey: "shelf") }

    func copyFiles(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    func airDrop(_ urls: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
    }

    func pickApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK {
            for u in p.urls where !apps.contains(u) { apps.append(u) }
            saveApps()
        }
    }
    func removeApp(_ u: URL) { apps.removeAll { $0 == u }; saveApps() }
    private func saveApps() { defaults.set(apps.map(\.path), forKey: "apps") }

    // MARK: clipboard

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
    func togglePin(_ s: String) {
        if let i = pins.firstIndex(of: s) { pins.remove(at: i) } else { pins.insert(s, at: 0) }
        defaults.set(pins, forKey: "pins")
    }
    var shownClips: [String] {
        let all = pins + clips.filter { !pins.contains($0) }, q = clipQuery.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(q) }
    }
    func clearClips() { clips = [] }

    // MARK: timer and keep awake

    func setTimer(_ minutes: Int) { running = false; total = minutes * 60; left = total }
    func startStop() {
        if running { running = false }
        else { endsAt = Date().addingTimeInterval(Double(left)); running = true }
    }
    func reset() { running = false; left = total }

    /// nil = off, 0 = until turned off, otherwise minutes
    func keepAwake(_ minutes: Int?) {
        if awakeID != 0 { IOPMAssertionRelease(awakeID); awakeID = 0 }
        awake = nil; awakeUntil = nil
        guard let m = minutes else { return }
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "DynoNotch keep awake" as CFString, &awakeID) == kIOReturnSuccess else { return }
        if m == 0 { awake = "On until you turn it off" }
        else {
            awakeUntil = Date().addingTimeInterval(Double(m) * 60)
            awake = "On until \(awakeUntil!.formatted(date: .omitted, time: .shortened))"
        }
    }

    // MARK: system

    func readBattery() {
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
           let src = list.first,
           let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
           let pct = d[kIOPSCurrentCapacityKey] as? Int {
            let now = (pct: pct, charging: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
            if let f = batteryFlash(battery, now) { show(f, for: 3) }
            if battery?.pct != now.pct || battery?.charging != now.charging { battery = now }
        }
    }

    func stats() {
        readBattery()
        var load = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) }
        }
        if r == KERN_SUCCESS {
            let busy = Double(load.cpu_ticks.0) + Double(load.cpu_ticks.1) + Double(load.cpu_ticks.3)
            let all = busy + Double(load.cpu_ticks.2)
            if all > cpuPrev.all { cpu = Int(100 * (busy - cpuPrev.busy) / (all - cpuPrev.all)) }
            cpuPrev = (busy, all)
        }
        var vm = vm_statistics64()
        var vn = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let vr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vn)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vn) }
        }
        if vr == KERN_SUCCESS {
            let pages = Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
            mem = Int(100 * pages * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory))
        }
    }

    // MARK: audio

    private func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let r = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return r == noErr && id != 0 ? id : nil
    }
    private func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private let mainVolume: AudioObjectPropertySelector = 0x766d7663 // 'vmvc'

    private func get<T>(_ dev: AudioDeviceID, _ a: AudioObjectPropertyAddress, _ start: T) -> T? {
        var a = a, v = start, size = UInt32(MemoryLayout<T>.size)
        let r = withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(dev, &a, 0, nil, &size, $0) }
        return r == noErr ? v : nil
    }
    @discardableResult private func set<T>(_ dev: AudioDeviceID, _ a: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var a = a, v = value
        var ok = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(dev, &a, &ok) == noErr, ok.boolValue else { return false }
        return withUnsafePointer(to: &v) { AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0) } == noErr
    }

    func readVolume() -> Float? {
        guard let d = device(kAudioHardwarePropertyDefaultOutputDevice) else { return nil }
        return get(d, address(mainVolume, kAudioDevicePropertyScopeOutput), Float32(0))
    }
    func setVolume(_ v: Float) {
        guard let d = device(kAudioHardwarePropertyDefaultOutputDevice) else { return }
        set(d, address(mainVolume, kAudioDevicePropertyScopeOutput), Float32(v))
        volume = v
    }

    func loadSpeakers() {
        var a = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), size = UInt32(0)
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return }
        speakers = ids.compactMap { id in
            var out = address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput), n = UInt32(0)
            guard AudioObjectGetPropertyDataSize(id, &out, 0, nil, &n) == noErr, n > 0 else { return nil }
            var nameAt = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal), name: Unmanaged<CFString>?
            var len = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAt, 0, nil, &len, &name) == noErr, let name else { return nil }
            return Speaker(id: id, name: name.takeRetainedValue() as String)
        }
        speaker = device(kAudioHardwarePropertyDefaultOutputDevice) ?? 0
    }
    func use(_ s: Speaker) {
        set(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal), s.id)
        speaker = device(kAudioHardwarePropertyDefaultOutputDevice) ?? 0
        volume = readVolume() ?? volume
    }

    func readMicMuted() -> Bool {
        guard let d = device(kAudioHardwarePropertyDefaultInputDevice) else { return false }
        if let m = get(d, address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput), UInt32(0)), m == 1 { return true }
        return get(d, address(mainVolume, kAudioDevicePropertyScopeInput), Float32(1)) == 0
    }
    func toggleMic() {
        guard let d = device(kAudioHardwarePropertyDefaultInputDevice) else { return }
        let mute = !readMicMuted()
        let vol = address(mainVolume, kAudioDevicePropertyScopeInput)
        if !set(d, address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput), UInt32(mute ? 1 : 0)) {
            if mute { oldMicVolume = get(d, vol, Float32(1)) ?? 1; set(d, vol, Float32(0)) }
            else { set(d, vol, oldMicVolume > 0 ? oldMicVolume : 1) }
        }
        micMuted = readMicMuted()
        micStuck = micMuted != mute
    }

    func pickColor() {
        NSColorSampler().show { [weak self] c in
            guard let c = c?.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255 + 0.5),
                             Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
            self?.pickedColor = hex
            self?.copy(hex)
        }
    }

    // MARK: calendar and reminders

    func connectAgenda() {
        NSApp.activate(ignoringOtherApps: true)
        events_.requestFullAccessToEvents { [weak self] _, _ in
            self?.events_.requestFullAccessToReminders { _, _ in
                DispatchQueue.main.async { self?.loadAgenda(ask: true) }
            }
        }
    }

    var agendaAllowed: Bool {
        demo || EKEventStore.authorizationStatus(for: .event) == .fullAccess
            || EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func loadAgenda(ask: Bool) {
        if demo { return }
        if !agendaAllowed {
            if ask { agendaMessage = "Access is off. Turn it on in System Settings → Privacy & Security." }
            return
        }
        agendaMessage = nil
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let now = Date()
            let p = events_.predicateForEvents(withStart: now, end: now.addingTimeInterval(7 * 86400), calendars: nil)
            events = events_.events(matching: p).sorted { $0.startDate < $1.startDate }.prefix(20).map {
                Item(title: $0.title ?? "Untitled",
                     detail: $0.isAllDay ? $0.startDate.formatted(.dateTime.weekday(.abbreviated)) : $0.startDate.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
                     start: $0.isAllDay ? nil : $0.startDate, join: meetingLink([$0.url?.absoluteString, $0.location, $0.notes]))
            }
            soon = events.first { e in e.start.map { $0 > now && $0.timeIntervalSince(now) <= 600 } ?? false }
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            let p = events_.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            events_.fetchReminders(matching: p) { [weak self] list in
                let items = (list ?? []).prefix(30).map { Item(title: $0.title ?? "", detail: "", reminder: $0.calendarItemIdentifier) }
                DispatchQueue.main.async { self?.reminders = items }
            }
        }
    }

    func addReminder() {
        let text = newReminder.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let cal = events_.defaultCalendarForNewReminders() else { return }
        let r = EKReminder(eventStore: events_)
        r.title = text; r.calendar = cal
        if (try? events_.save(r, commit: true)) != nil { newReminder = ""; loadAgenda(ask: false) }
    }

    func finish(_ i: Item) {
        guard let id = i.reminder, let r = events_.calendarItem(withIdentifier: id) as? EKReminder else { return }
        r.isCompleted = true
        if (try? events_.save(r, commit: true)) != nil { reminders.removeAll { $0.id == i.id } }
    }

    // MARK: Claude Code usage, counted from its local logs

    func scanUsage() {
        if demo || scanning || Date().timeIntervalSince(scanned) < 180 { return }
        scanned = Date()
        scanning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.countUsage()
            DispatchQueue.main.async { self?.usage = result; self?.scanning = false }
        }
    }

    static func countUsage() -> [Usage] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let now = Date()
        let spans: [(String, Date)] = [("Last 5 hours", now.addingTimeInterval(-5 * 3600)),
                                       ("Today", Calendar.current.startOfDay(for: now)),
                                       ("Last 7 days", now.addingTimeInterval(-7 * 86400))]
        let oldest = spans[2].1
        var out = spans.map { Usage(label: $0.0) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seen = Set<String>()
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        for case let url as URL in walk where url.pathExtension == "jsonl" {
            guard let m = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m > oldest else { continue }
            autoreleasepool {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
                text.enumerateLines { line, _ in
                    guard line.contains("\"usage\""),
                          let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                          let msg = o["message"] as? [String: Any], let u = msg["usage"] as? [String: Any],
                          let ts = o["timestamp"] as? String, let when = iso.date(from: ts), when > oldest,
                          let id = msg["id"] as? String, seen.insert(id).inserted else { return }
                    let n = ["input_tokens", "output_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + (u[$1] as? Int ?? 0) }
                    for i in spans.indices where when > spans[i].1 { out[i].tokens += n; out[i].replies += 1 }
                }
            }
        }
        return out
    }

    // made-up data for screenshots
    private func loadDemo() {
        track = Track(app: "Music", title: "Porch Light", artist: "The Sample Band", playing: true, pos: 74, length: 212)
        speakers = [Speaker(id: 1, name: "MacBook Speakers"), Speaker(id: 2, name: "Headphones")]; speaker = 1
        shelf = ["Brand guide.pdf", "cover.png", "demo.mov", "notes.txt"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        pins = ["hello@example.com"]
        clips = ["https://example.com/launch-checklist", "#F2A65A", "Meet at the library at 4", "npm run build"]
        note = "Ideas for Friday\n• ship the landing page\n• record a 20 second demo"
        apps = ["/System/Applications/Notes.app", "/System/Applications/Calculator.app", "/System/Applications/Music.app",
                "/System/Applications/Mail.app", "/System/Applications/Maps.app", "/System/Applications/Utilities/Terminal.app"]
            .map { URL(fileURLWithPath: $0) }
        left = 18 * 60 + 42; running = true; sessions = 3
        battery = (84, true); cpu = 12; mem = 61; volume = 0.55
        events = [Item(title: "Design review", detail: "Tue 3:30 PM", join: URL(string: "https://meet.google.com/demo")), Item(title: "Study group", detail: "Wed 4:00 PM")]
        reminders = [Item(title: "Water the plants", detail: "", reminder: "a"), Item(title: "Send the invoice", detail: "", reminder: "b")]
        usage = [Usage(label: "Last 5 hours", tokens: 412_000, replies: 86), Usage(label: "Today", tokens: 1_280_000, replies: 240),
                 Usage(label: "Last 7 days", tokens: 6_900_000, replies: 1310)]
    }
}
