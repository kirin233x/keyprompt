import AppKit
import Darwin

final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the floating glass panel. Never activates, never takes focus.
///
/// The panel is created on demand and destroyed as soon as it is hidden:
/// its backing store (width × height × 4 bytes × Retina scale²) is by far the
/// largest allocation in the app, so idle memory stays at the framework baseline.
final class OverlayController {
    private let radius: CGFloat = 18
    private var panel: OverlayPanel?
    private var effect: NSVisualEffectView?
    private var sheet: SheetView?
    private var generation = 0
    private(set) var isVisible = false

    func show(_ c: SheetContent) {
        generation += 1
        let p = panel ?? makePanel()
        place(c)
        if !isVisible {
            isVisible = true
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                p.animator().alphaValue = 1
            }
        }
    }

    func update(_ c: SheetContent) {
        guard isVisible else { return }
        place(c)
    }

    func hide() {
        guard isVisible, let p = panel else { return }
        isVisible = false
        generation += 1
        let gen = generation
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.generation == gen else { return }
            self.teardown()
        })
    }

    private func makePanel() -> OverlayPanel {
        let p = OverlayPanel()
        let e = NSVisualEffectView()
        e.material = .hudWindow
        e.blendingMode = .behindWindow
        e.state = .active
        e.maskImage = Self.mask(radius)
        let s = SheetView()
        s.cornerRadius = radius
        s.autoresizingMask = [.width, .height]
        e.addSubview(s)
        p.contentView = e
        panel = p; effect = e; sheet = s
        return p
    }

    private func teardown() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil; effect = nil; sheet = nil
        // Hand freed pages back to the OS so the footprint actually drops.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            _ = malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func place(_ c: SheetContent) {
        guard let panel, let effect, let sheet else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }

        let size = sheet.set(c, maxSize: NSSize(width: vf.width * 0.92, height: vf.height * 0.86))
        var origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2 + vf.height * 0.03)
        origin.y = min(max(origin.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: origin, size: size).integral, display: true)
        sheet.frame = effect.bounds
        sheet.needsDisplay = true
        panel.invalidateShadow()
    }

    private static func mask(_ r: CGFloat) -> NSImage {
        let d = r * 2 + 1
        let img = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}
