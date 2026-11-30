import AppKit
import CoreGraphics

enum Trigger: String, CaseIterable {
    case escape, command, rightCommand, control

    var title: String {
        switch self {
        case .escape: return "长按 Esc"
        case .command: return "按住 ⌘"
        case .rightCommand: return "按住右侧 ⌘"
        case .control: return "按住 ⌃"
        }
    }
}

/// Detects "trigger held for `delay` seconds".
///
/// It never talks to other apps by itself: nothing happens until the hold
/// actually completes, so ordinary typing and ⌘C / ⌘V are not affected.
final class HoldDetector {
    var delay: TimeInterval = 0.5
    var trigger: Trigger = .escape
    var onTrigger: () -> Void = {}   // held long enough → show
    var onEnd: () -> Void = {}       // released / interrupted → hide

    private var monitors: [Any] = []
    private var timer: Timer?
    private var active = false
    private var armed = true         // modifier mode: true only after all modifiers were released
    private let escTap = EscapeTap()

    func start() {
        stop()
        switch trigger {
        case .escape:
            escTap.delay = delay
            escTap.onTrigger = { [weak self] in self?.active = true; self?.onTrigger() }
            escTap.onEnd = { [weak self] in self?.finish() }
            escTap.start()
        case .command, .rightCommand, .control:
            startModifierMonitors()
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        escTap.stop()
        reset()
    }

    func reset() {
        cancelTimer()
        escTap.cancel()
        finish()
    }

    private func finish() {
        if active { active = false; onEnd() }
    }

    // MARK: - Modifier keys (passive monitors, never block or alter events)

    private func startModifierMonitors() {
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

    private static func clean(_ f: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        f.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
    }

    private func matches(_ e: NSEvent) -> Bool {
        let flags = Self.clean(e.modifierFlags)
        switch trigger {
        case .command: return flags == .command
        case .control: return flags == .control
        case .rightCommand:
            // Device-dependent bits: 0x08 left ⌘, 0x10 right ⌘.
            let raw = e.modifierFlags.rawValue
            return flags == .command && raw & 0x10 != 0 && raw & 0x08 == 0
        case .escape: return false
        }
    }

    private func flagsChanged(_ e: NSEvent) {
        if matches(e) {
            guard armed, timer == nil, !active else { return }
            armed = false
            let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.timer = nil
                self.active = true
                self.onTrigger()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            cancelTimer()
            finish()
            armed = Self.clean(e.modifierFlags).isEmpty
        }
    }

    private func interrupt() {
        // Typing with no modifiers held must not disarm; a combo must.
        armed = Self.clean(NSEvent.modifierFlags).isEmpty
        cancelTimer()
        finish()
    }

    private func cancelTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// Long-press Esc via an active event tap.
///
/// A plain Esc must still reach the app, but a long press must not (it would
/// close dialogs, leave full screen…). So the Esc key-down is held back:
/// - released before `delay` → a synthetic Esc down+up is posted (a normal tap)
/// - held past `delay`       → the panel shows; the app never sees this Esc
/// Any other key pressed while Esc is held back flushes Esc first, so Esc-combos still work.
final class EscapeTap {
    var delay: TimeInterval = 0.5
    var onTrigger: () -> Void = {}
    var onEnd: () -> Void = {}

    private enum State { case idle, pending, active }
    private var state = State.idle
    private var timer: Timer?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private static let escKey: Int64 = 53
    private static let marker: Int64 = 0x4B50_4553   // tags our own synthetic events

    func start() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                        callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let this = Unmanaged<EscapeTap>.fromOpaque(refcon).takeUnretainedValue()
            return this.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else {
            NSLog("KeyPrompt: could not create event tap")
            return
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    func stop() {
        cancel()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    /// Abort a pending press without losing the user's Esc.
    func cancel() {
        if state == .pending { timer?.invalidate(); timer = nil; postEsc(down: true); postEsc(down: false) }
        state = .idle
    }

    /// Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.marker { return false }

        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if key != Self.escKey {
            if type == .keyDown {
                switch state {
                case .pending:
                    // Esc + another key: deliver the Esc first, then let this key through.
                    timer?.invalidate(); timer = nil
                    postEsc(down: true)
                    state = .idle
                case .active:
                    state = .idle
                    onEnd()
                case .idle:
                    break
                }
            }
            return false
        }

        // Leave ⌘Esc, ⌥⌘Esc etc. untouched.
        let mods: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        if !event.flags.intersection(mods).isEmpty && state == .idle { return false }

        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        switch (type, state) {
        case (.keyDown, .idle):
            if isRepeat { return false }
            state = .pending
            let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
                guard let self, self.state == .pending else { return }
                self.timer = nil
                self.state = .active
                self.onTrigger()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            return true
        case (.keyDown, _):
            return true                         // auto-repeat while held
        case (.keyUp, .pending):
            timer?.invalidate(); timer = nil
            state = .idle
            postEsc(down: true)
            postEsc(down: false)
            return true
        case (.keyUp, .active):
            state = .idle
            onEnd()
            return true
        default:
            return false
        }
    }

    private func postEsc(down: Bool) {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(Self.escKey), keyDown: down) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        e.post(tap: .cgSessionEventTap)
    }
}
