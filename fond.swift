import AppKit
// Une fenêtre qui bouge sans cesse sous l'encoche, comme une page qui défile ou une vidéo.
final class Fond: NSObject, NSApplicationDelegate {
    var window: NSWindow!, link: CADisplayLink?, square = CALayer(), t = 0.0
    func applicationDidFinishLaunching(_ n: Notification) {
        let screen = NSScreen.main!.frame
        window = NSWindow(contentRect: NSRect(x: screen.midX - 500, y: screen.maxY - 760, width: 1000, height: 730), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView!.wantsLayer = true
        window.contentView!.layer!.backgroundColor = NSColor.darkGray.cgColor
        square.backgroundColor = NSColor.systemTeal.cgColor
        square.frame = CGRect(x: 0, y: 380, width: 340, height: 340)
        window.contentView!.layer!.addSublayer(square)
        window.orderFrontRegardless()
        link = NSScreen.main!.displayLink(target: self, selector: #selector(step))
        link!.add(to: .main, forMode: .common)
    }
    @objc func step() {
        t += 1.0 / 60
        CATransaction.begin(); CATransaction.setDisableActions(true)
        square.position.x = 500 + 320 * sin(t * 2)
        CATransaction.commit()
    }
}
let app = NSApplication.shared, me = Fond(); app.delegate = me; app.setActivationPolicy(.accessory); app.run()
