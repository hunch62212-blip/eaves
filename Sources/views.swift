import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

let accent = Color(red: 0.95, green: 0.65, blue: 0.35)
let cardFill = Color.white.opacity(0.08)

struct Root: View {
    @ObservedObject var ui: UI
    @ObservedObject var store: Store

    var body: some View {
        Group { if ui.open { open } else { closed } }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .tint(accent)
    }

    var closed: some View {
        HStack(spacing: 0) {
            if store.hasLive {
                Group {
                    if let f = store.flash { Image(systemName: f.icon) }
                    else if let e = store.soon { Image(systemName: e.join == nil ? "calendar" : "video.fill") }
                    else if store.track?.playing == true { Artwork(image: store.art, size: 18) }
                    else { Image(systemName: "timer") }
                }.frame(width: 56)
                Spacer(minLength: 0)
                Group {
                    if let f = store.flash { Text(f.text) }
                    else if let s = store.soon?.start { Text("\(max(1, Int((s.timeIntervalSinceNow / 60).rounded(.up))))m") }
                    else if store.running { Text(clock(store.left)) }
                    else { Image(systemName: "waveform") }
                }.frame(width: 56)
            }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Shape_(radius: 10).fill(Color.black.opacity(ui.hasNotch || store.hasLive ? 1 : 0.85)))
    }

    var open: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases.filter { !ui.hidden.contains($0) || $0 == ui.tab }, id: \.self) { t in
                    Button { ui.tab = t } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.icon)
                            if ui.tab == t { Text(t.title) }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(Capsule().fill(ui.tab == t ? accent : cardFill))
                        .foregroundStyle(ui.tab == t ? Color.black : Color.white.opacity(0.75))
                    }
                    .buttonStyle(.plain).help(t.title)
                }
            }
            .padding(.top, ui.notch.height + 2)
            Group {
                switch ui.tab {
                case .home: HomeTab(store: store)
                case .shelf: ShelfTab(store: store)
                case .clips: ClipsTab(store: store)
                case .focus: FocusTab(store: store)
                case .notes: NotesTab(store: store)
                case .apps: AppsTab(store: store)
                case .agenda: AgendaTab(store: store)
                case .mirror: MirrorTab(store: store)
                case .claude: ClaudeTab(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 18).padding(.bottom, 14)
        .foregroundStyle(.white)
        .background(Shape_(radius: 26).fill(Color.black))
    }
}

/// square top, rounded bottom, so it looks like it grows out of the screen edge
struct Shape_: Shape {
    let radius: CGFloat
    func path(in r: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius).path(in: r)
    }
}

func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

struct Chip: View {
    let title: String
    var icon: String?
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                if !title.isEmpty { Text(title) }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(on ? accent : cardFill))
            .foregroundStyle(on ? Color.black : Color.white)
        }.buttonStyle(.plain)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(cardFill))
    }
}

struct Empty: View {
    let icon: String, text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 24))
            Text(text).font(.system(size: 12)).multilineTextAlignment(.center)
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable() }
            else {
                LinearGradient(colors: [accent, Color(red: 0.55, green: 0.25, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.45)).foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

struct SongBar: View {
    @ObservedObject var store: Store
    let track: Track
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            let at = store.scrub ?? track.position(demo ? track.at : now.date)
            HStack(spacing: 6) {
                Text(clock(Int(at)))
                Slider(value: Binding(get: { at }, set: { store.scrub = $0 }), in: 0...track.length) { editing in
                    if !editing, let to = store.scrub { store.seek(to); store.scrub = nil }
                }.controlSize(.mini)
                Text(clock(Int(track.length)))
            }.font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct HomeTab: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 10) {
            Card {
                if let t = store.track {
                    HStack(spacing: 12) {
                        Artwork(image: store.art, size: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                            Text(t.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                            if t.length > 0 { SongBar(store: store, track: t) }
                            HStack(spacing: 18) {
                                button("backward.fill") { store.control("previous track") }
                                button(t.playing ? "pause.fill" : "play.fill") { store.control("playpause") }
                                button("forward.fill") { store.control("next track") }
                            }.padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    Empty(icon: "music.note", text: store.musicBlocked
                          ? "Allow DynoNotch to control your music in\nSystem Settings → Privacy → Automation"
                          : "Play something in Music or Spotify")
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    Text(Date().formatted(.dateTime.weekday(.wide).month().day())).font(.system(size: 13, weight: .bold))
                    HStack(spacing: 12) {
                        if let b = store.battery { stat(b.charging ? "battery.100percent.bolt" : "battery.75percent", "\(b.pct)%") }
                        stat("cpu", "\(store.cpu)%")
                        stat("memorychip", "\(store.mem)%")
                    }
                    HStack(spacing: 6) {
                        Menu {
                            ForEach(store.speakers) { s in
                                Button { store.use(s) } label: { if s.id == store.speaker { Label(s.name, systemImage: "checkmark") } else { Text(s.name) } }
                            }
                        } label: { Image(systemName: "speaker.wave.2.fill").font(.system(size: 11)) }
                            .menuStyle(.borderlessButton).fixedSize().help("Choose where sound plays")
                        Slider(value: Binding(get: { Double(store.volume) }, set: { store.setVolume(Float($0)) }), in: 0...1)
                            .controlSize(.small)
                    }
                    Chip(title: store.pickedColor.map { "\($0) copied" } ?? "Pick a color", icon: "eyedropper") { store.pickColor() }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 220)
        }
    }
    func button(_ icon: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: icon).font(.system(size: 18)) }.buttonStyle(.plain)
    }
    func stat(_ icon: String, _ v: String) -> some View {
        HStack(spacing: 4) { Image(systemName: icon); Text(v).monospacedDigit() }.font(.system(size: 11)).foregroundStyle(.secondary)
    }
}

func icon(for u: URL) -> NSImage {
    if demo && u.path.hasPrefix("/tmp/") {
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: u.pathExtension) ?? .data)
    }
    return NSWorkspace.shared.icon(forFile: u.path)
}

struct ShelfTab: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(spacing: 8) {
            if store.shelf.isEmpty { Empty(icon: "tray.and.arrow.down", text: "Drag files up here to park them") }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.shelf, id: \.self) { u in
                            VStack(spacing: 6) {
                                Image(nsImage: icon(for: u)).resizable().frame(width: 52, height: 52)
                                Text(u.lastPathComponent).font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 92, height: 100)
                            .background(RoundedRectangle(cornerRadius: 12).fill(cardFill))
                            .onDrag { NSItemProvider(object: u as NSURL) }
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(u) }
                            .contextMenu {
                                Button("Open") { NSWorkspace.shared.open(u) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                                Button("Copy") { store.copyFiles([u]) }
                                Button("AirDrop") { store.airDrop([u]) }
                                Button("Remove from Shelf") { store.removeFromShelf(u) }
                            }
                        }
                    }
                }.frame(maxHeight: .infinity)
                HStack {
                    Text("Drag out to use · right-click for more").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Chip(title: "Copy all", icon: "doc.on.doc") { store.copyFiles(store.shelf) }
                    Chip(title: "AirDrop all", icon: "dot.radiowaves.left.and.right") { store.airDrop(store.shelf) }
                    Chip(title: "Clear", icon: "xmark") { store.clearShelf() }
                }
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u { DispatchQueue.main.async { store.addToShelf([u]) } }
                }
            }
            return true
        }
    }
}

struct ClipsTab: View {
    @ObservedObject var store: Store
    var body: some View {
        let list = store.shownClips
        VStack(spacing: 6) {
            if !list.isEmpty || !store.clipQuery.isEmpty {
                TextField("Search what you copied", text: $store.clipQuery).textFieldStyle(.roundedBorder)
            }
            if list.isEmpty && !store.clipQuery.isEmpty { Empty(icon: "magnifyingglass", text: "Nothing matches") }
            else if list.isEmpty { Empty(icon: "doc.on.clipboard", text: "Text you copy shows up here.\nPassword managers are skipped.") }
            else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(list, id: \.self) { s in
                            HStack {
                                Button { store.copy(s) } label: {
                                    Text(s.prefix(160).replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 12)).lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Click to copy")
                                Button { store.togglePin(s) } label: {
                                    Image(systemName: store.pins.contains(s) ? "pin.fill" : "pin")
                                        .foregroundStyle(store.pins.contains(s) ? accent : Color.gray)
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(cardFill))
                        }
                    }
                }
                HStack {
                    Text("Click to copy").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Chip(title: "Clear history", icon: "trash") { store.clearClips() }
                }
            }
        }
    }
}

struct FocusTab: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 10) {
            Card {
                VStack(spacing: 8) {
                    Text(clock(store.left)).font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                    ProgressView(value: Double(store.total - store.left), total: Double(max(store.total, 1)))
                    HStack {
                        Chip(title: store.running ? "Pause" : "Start", icon: store.running ? "pause.fill" : "play.fill", on: true) { store.startStop() }
                        Chip(title: "Reset") { store.reset() }
                    }
                    HStack(spacing: 4) {
                        ForEach([5, 15, 25, 50], id: \.self) { m in Chip(title: "\(m)m", on: store.total == m * 60) { store.setTimer(m) } }
                    }
                }
            }
            Card {
                VStack(spacing: 8) {
                    Image(systemName: store.awake == nil ? "cup.and.saucer" : "cup.and.saucer.fill").font(.system(size: 26)).foregroundStyle(accent)
                    Text(store.awake ?? "Keep your screen awake").font(.system(size: 12))
                    HStack(spacing: 4) {
                        Chip(title: "30m") { store.keepAwake(30) }
                        Chip(title: "2h") { store.keepAwake(120) }
                        Chip(title: "∞") { store.keepAwake(0) }
                        if store.awake != nil { Chip(title: "Off") { store.keepAwake(nil) } }
                    }
                    Text(store.sessions == 1 ? "1 focus session today" : "\(store.sessions) focus sessions today").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct NotesTab: View {
    @ObservedObject var store: Store
    var body: some View {
        Card {
            TextEditor(text: $store.note).font(.system(size: 13)).scrollContentBackground(.hidden)
        }
    }
}

struct AppsTab: View {
    @ObservedObject var store: Store
    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 10) {
                ForEach(store.apps, id: \.self) { u in
                    Button { NSWorkspace.shared.open(u) } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: icon(for: u)).resizable().frame(width: 40, height: 40)
                            Text(u.deletingPathExtension().lastPathComponent).font(.system(size: 10)).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Remove") { store.removeApp(u) } }
                }
                Button { store.pickApp() } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 18)).frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 10).fill(cardFill))
                        Text("Add").font(.system(size: 10))
                    }
                }.buttonStyle(.plain)
            }
        }
    }
}

struct AgendaTab: View {
    @ObservedObject var store: Store
    var body: some View {
        if !store.agendaAllowed {
            VStack(spacing: 10) {
                Empty(icon: "calendar", text: store.agendaMessage ?? "See your next events and reminders here")
                Chip(title: "Connect Calendar & Reminders", on: true) { store.connectAgenda() }
            }
        } else {
            HStack(spacing: 10) {
                column("Next 7 days", store.events, "No events")
                VStack(spacing: 6) {
                    column("Reminders", store.reminders, "Nothing to do")
                    TextField("Add a reminder, press Return", text: $store.newReminder)
                        .textFieldStyle(.roundedBorder).onSubmit { store.addReminder() }
                }
            }
        }
    }
    func column(_ title: String, _ items: [Item], _ none: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(accent)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if items.isEmpty { Text(none).font(.system(size: 12)).foregroundStyle(.secondary) }
                        ForEach(items) { i in
                            HStack {
                                if i.reminder != nil {
                                    Button { store.finish(i) } label: { Image(systemName: "circle") }.buttonStyle(.plain).help("Mark as done")
                                }
                                Text(i.title).lineLimit(1); Spacer(); Text(i.detail).foregroundStyle(.secondary)
                                if let u = i.join { Chip(title: "Join", icon: "video.fill", on: true) { NSWorkspace.shared.open(u) } }
                            }.font(.system(size: 12))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct Camera: NSViewRepresentable {
    final class Preview: NSView {
        let session = AVCaptureSession()
        func run() {
            guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let l = AVCaptureVideoPreviewLayer(session: session)
            l.videoGravity = .resizeAspectFill
            l.connection?.automaticallyAdjustsVideoMirroring = false
            l.connection?.isVideoMirrored = true
            wantsLayer = true
            l.frame = bounds
            l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(l)
            DispatchQueue.global().async { self.session.startRunning() }
        }
    }
    func makeNSView(context: Context) -> Preview {
        let v = Preview()
        AVCaptureDevice.requestAccess(for: .video) { ok in if ok { DispatchQueue.main.async { v.run() } } }
        return v
    }
    func updateNSView(_ v: Preview, context: Context) {}
    static func dismantleNSView(_ v: Preview, coordinator: ()) {
        DispatchQueue.global().async { v.session.stopRunning() }
    }
}

struct MirrorTab: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 10) {
            Group {
                if demo { Card { Empty(icon: "person.crop.rectangle", text: "Your camera preview") } }
                else { Camera().background(cardFill).clipShape(RoundedRectangle(cornerRadius: 14)) }
            }
            Card {
                VStack(spacing: 10) {
                    Image(systemName: store.micMuted ? "mic.slash.fill" : "mic.fill").font(.system(size: 30))
                        .foregroundStyle(store.micMuted ? Color.red : accent)
                    Chip(title: store.micMuted ? "Unmute mic" : "Mute mic", on: !store.micMuted) { store.toggleMic() }
                    Text(store.micStuck ? "This mic can't be muted by apps" : "Mutes every app at once").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.frame(width: 190)
        }
    }
}

struct ClaudeTab: View {
    @ObservedObject var store: Store
    var body: some View {
        VStack(spacing: 8) {
            if store.usage.isEmpty { Empty(icon: "sparkles", text: "Counting…") }
            else if store.usage.reduce(0, { $0 + $1.replies }) == 0 {
                Empty(icon: "sparkles", text: "No Claude Code activity in the last 7 days")
            } else {
                HStack(spacing: 10) {
                    ForEach(store.usage, id: \.label) { u in
                        Card {
                            VStack(spacing: 6) {
                                Text(u.label).font(.system(size: 12)).foregroundStyle(.secondary)
                                Text(short(u.tokens)).font(.system(size: 30, weight: .bold, design: .rounded))
                                Text("tokens · \(u.replies) replies").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("Counted on this Mac from Claude Code's logs. Cache reads not included.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .onAppear { store.scanUsage() }
    }
    func short(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? "\(n / 1000)k" : "\(n)"
    }
}
