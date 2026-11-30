import AppKit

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
final class OverlayController {
    private let radius: CGFloat = 18
    private let panel = OverlayPanel()
    private let effect = NSVisualEffectView()
    private let sheet = SheetView()
    private var generation = 0
    private(set) var isVisible = false

    init() {
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.mask(radius)
        sheet.cornerRadius = radius
        sheet.autoresizingMask = [.width, .height]
        effect.addSubview(sheet)
        panel.contentView = effect
    }

    func show(_ c: SheetContent) {
        generation += 1
        place(c)
        if !isVisible {
            isVisible = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func update(_ c: SheetContent) {
        guard isVisible else { return }
        place(c)
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        generation += 1
        let gen = generation
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.09
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.generation == gen else { return }
            self.panel.orderOut(nil)
            self.sheet.clear()
        })
    }

    private func place(_ c: SheetContent) {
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
