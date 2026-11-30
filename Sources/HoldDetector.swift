import AppKit

/// Detects "⌘ held alone for `delay` seconds".
/// Fires only when ⌘ goes down from a clean state, and is cancelled by any
/// other key, modifier or mouse action — so normal ⌘C / ⌘-click never trigger it.
final class HoldDetector {
    var delay: TimeInterval = 0.5
    var onBegin: () -> Void = {}     // ⌘ went down (good moment to prefetch)
    var onTrigger: () -> Void = {}   // held long enough → show
    var onEnd: () -> Void = {}       // released / interrupted → hide

    private var monitors: [Any] = []
    private var timer: Timer?
    private var armed = true         // true only after all modifiers were released
    private var active = false

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            self?.flagsChanged(e)
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            self?.flagsChanged(e); return e
        }) { monitors.append(m) }
        let interrupts: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: interrupts, handler: { [weak self] _ in
            self?.interrupt()
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        reset()
    }

    func reset() {
        cancelTimer()
        if active { active = false; onEnd() }
    }

    private func flagsChanged(_ e: NSEvent) {
        let flags = Self.clean(e.modifierFlags)

        if flags == .command {
            guard armed, timer == nil, !active else { return }
            armed = false
            onBegin()
            let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.timer = nil
                self.active = true
                self.onTrigger()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            reset()
            armed = flags.isEmpty
        }
    }

    private func interrupt() {
        // Typing with no modifiers held must not disarm; a ⌘-combo must.
        armed = Self.clean(NSEvent.modifierFlags).isEmpty
        reset()
    }

    private static func clean(_ f: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        f.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }
}
