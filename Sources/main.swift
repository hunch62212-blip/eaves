import AppKit
import SwiftUI
import Carbon.HIToolbox
import ServiceManagement

let demo = ProcessInfo.processInfo.environment["DYNONOTCH_DEMO"] != nil || CommandLine.arguments.contains("--shots")

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    // allow sitting over the menu bar / notch
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

final class UI: ObservableObject {
    @Published var open = false
    @Published var tab = Tab.home
    @Published var notch = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    @Published var hidden = Set((UserDefaults.standard.stringArray(forKey: "hiddenTabs") ?? []).compactMap(Tab.init)) {
        didSet { UserDefaults.standard.set(hidden.map(\.rawValue), forKey: "hiddenTabs") }
    }
}

enum Tab: String, CaseIterable {
    case home, shelf, clips, focus, notes, apps, agenda, mirror, claude
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "tray.full.fill"
        case .clips: return "doc.on.clipboard.fill"
        case .focus: return "timer"
        case .notes: return "note.text"
        case .apps: return "square.grid.2x2.fill"
        case .agenda: return "calendar"
        case .mirror: return "camera.fill"
        case .claude: return "sparkles"
        }
    }
    var title: String {
        switch self {
        case .home: return "Home"; case .shelf: return "Shelf"; case .clips: return "Clipboard"
        case .focus: return "Focus"; case .notes: return "Notes"; case .apps: return "Apps"
        case .agenda: return "Agenda"; case .mirror: return "Mirror"; case .claude: return "Claude"
        }
    }
}

let openSize = CGSize(width: 620, height: 248)

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let ui = UI()
    let store = Store()
    var panel: Panel!
    var status: NSStatusItem!
    var inside = 0, outside = 0
    var dragCount = NSPasteboard(name: .drag).changeCount
    var hotKey: EventHotKeyRef?
    var menuOpen = false

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        let host = FirstMouseHost(rootView: Root(ui: ui, store: store))
        host.safeAreaRegions = [] // we pad for the notch ourselves
        panel.contentView = host
        NSApp.mainMenu = editMenu()
        place()
        panel.orderFrontRegardless()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "DynoNotch")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        NotificationCenter.default.addObserver(self, selector: #selector(place),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // stay open while a right-click or speaker menu is up
        for (name, on) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.menuOpen = on }
        }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.track() }
        RunLoop.main.add(t, forMode: .common)
        registerHotKey()
        store.onTimerDone = { [weak self] in self?.show(.focus); self?.outside = -60 }
        store.start()
    }

    // a menu nobody sees, so ⌘C ⌘V ⌘X ⌘A ⌘Z work in text fields
    func editMenu() -> NSMenu {
        let main = NSMenu(), item = main.addItem(withTitle: "Edit", action: nil, keyEquivalent: ""), edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
                                     ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
        }
        item.submenu = edit
        return main
    }

    var screen: NSScreen { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens[0] }

    var closedSize: CGSize {
        let wings: CGFloat = store.hasLive ? 112 : 0
        return CGSize(width: ui.notch.width + wings, height: ui.notch.height)
    }

    func frame(_ s: CGSize) -> NSRect {
        let f = screen.frame
        return NSRect(x: (f.midX - s.width / 2).rounded(), y: f.maxY - s.height, width: s.width, height: s.height)
    }

    @objc func place() {
        let s = screen
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            ui.hasNotch = true
            ui.notch = CGSize(width: s.frame.width - l.width - r.width + 2, height: s.safeAreaInsets.top)
        } else {
            ui.hasNotch = false
            ui.notch = CGSize(width: 130, height: max(22, s.frame.maxY - s.visibleFrame.maxY))
        }
        panel.setFrame(frame(ui.open ? openSize : closedSize), display: true)
    }

    func track() {
        let mouse = NSEvent.mouseLocation
        let down = NSEvent.pressedMouseButtons != 0
        let zone = panel.frame.insetBy(dx: -4, dy: -2)
        if !ui.open {
            if panel.frame.size != closedSize { panel.setFrame(frame(closedSize), display: true) }
            inside = zone.contains(mouse) ? inside + 1 : 0
            if inside >= 3 {
                // a file is being dragged up to the notch: go straight to the shelf
                let c = NSPasteboard(name: .drag).changeCount
                show(down && c != dragCount ? .shelf : ui.tab)
            }
            if !down { dragCount = NSPasteboard(name: .drag).changeCount }
        } else {
            let typing = panel.isKeyWindow && panel.firstResponder is NSTextView
            outside = zone.contains(mouse) || down || typing || menuOpen || NSColorPanel.shared.isVisible ? 0 : outside + 1
            if outside >= 6 { hide() }
        }
    }

    func show(_ tab: Tab) {
        ui.tab = tab
        outside = 0
        guard !ui.open else { return }
        panel.setFrame(frame(openSize), display: true)
        ui.open = true
        store.visible = true
        store.refresh()
    }

    func hide() {
        ui.open = false
        if ui.tab == .mirror { ui.tab = .home }
        store.visible = false
        inside = 0
        panel.makeFirstResponder(nil)
        panel.setFrame(frame(closedSize), display: true)
    }

    func toggle() {
        if ui.open { hide() } else {
            show(ui.tab)
            panel.makeKey()
            outside = -40 // time to move the mouse over
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add(menu, "Open DynoNotch  (⌃⌥E)", #selector(menuToggle))
        let login = add(menu, "Launch at Login", #selector(menuLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let tabs = NSMenu()
        for t in Tab.allCases where t != .home {
            let i = add(tabs, t.title, #selector(menuTab(_:)))
            i.representedObject = t.rawValue; i.state = ui.hidden.contains(t) ? .off : .on
        }
        menu.addItem(withTitle: "Show Tabs", action: nil, keyEquivalent: "").submenu = tabs
        menu.addItem(.separator())
        add(menu, "Quit DynoNotch", #selector(menuQuit))
    }

    @discardableResult func add(_ m: NSMenu, _ title: String, _ a: Selector) -> NSMenuItem {
        let i = m.addItem(withTitle: title, action: a, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc func menuToggle() { toggle() }
    @objc func menuTab(_ i: NSMenuItem) {
        guard let t = (i.representedObject as? String).flatMap(Tab.init) else { return }
        if ui.hidden.remove(t) == nil { ui.hidden.insert(t); if ui.tab == t { ui.tab = .home } }
    }
    @objc func menuQuit() { NSApp.terminate(nil) }
    @objc func menuLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue().toggle()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_E), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x45415645, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }
}

// buttons react on the first click even though the panel is not the active window
final class FirstMouseHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--check") { runChecks(); exit(0) }
if let i = CommandLine.arguments.firstIndex(of: "--shots") {
    renderShots(to: CommandLine.arguments[i + 1])
    exit(0)
}
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
