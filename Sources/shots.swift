import AppKit
import SwiftUI

/// Renders every tab with made-up data to PNG files, for the website.
func renderShots(to dir: String) {
    let ui = UI(), store = Store()
    ui.notch = CGSize(width: 190, height: 32); ui.hasNotch = true
    func shot(_ name: String, _ size: CGSize) {
        let host = NSHostingView(rootView: Root(ui: ui, store: store))
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -3000, y: -3000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = host
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        w.orderOut(nil)
    }
    shot("closed", CGSize(width: 302, height: 32))
    ui.open = true
    for t in Tab.allCases { ui.tab = t; shot(t.rawValue, openSize) }
}
