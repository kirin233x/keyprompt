import AppKit
import ServiceManagement

/// Small per-app cache so the sheet appears instantly on repeat presses.
final class ShortcutStore {
    private struct Entry { let groups: [ShortcutGroup]; let date: Date }
    private var cache: [pid_t: Entry] = [:]     // main thread only
    private var inflight = Set<pid_t>()
    private let queue = DispatchQueue(label: "keyprompt.ax", qos: .userInitiated)
    var onUpdate: (pid_t) -> Void = { _ in }

    func cached(_ pid: pid_t) -> [ShortcutGroup]? { cache[pid]?.groups }

    func refresh(_ pid: pid_t) {
        guard !inflight.contains(pid) else { return }
        if let e = cache[pid], Date().timeIntervalSince(e.date) < 3 { return }
        inflight.insert(pid)
        queue.async { [weak self] in
            let groups = MenuReader.read(pid: pid)
            DispatchQueue.main.async {
                guard let self else { return }
                self.inflight.remove(pid)
                self.cache[pid] = Entry(groups: groups, date: Date())
                if self.cache.count > 6, let oldest = self.cache.min(by: { $0.value.date < $1.value.date })?.key {
                    self.cache[oldest] = nil
                }
                self.onUpdate(pid)
            }
        }
    }

    func clear() { cache.removeAll() }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlay = OverlayController()
    private let detector = HoldDetector()
    private let store = ShortcutStore()
    private var permissionTimer: Timer?
    private var currentApp: NSRunningApplication?

    private static let delayKey = "holdDelay"
    private var holdDelay: TimeInterval {
        get { (UserDefaults.standard.object(forKey: Self.delayKey) as? Double) ?? 0.5 }
        set { UserDefaults.standard.set(newValue, forKey: Self.delayKey); detector.delay = newValue }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "command", accessibilityDescription: "KeyPrompt")
            img?.isTemplate = true
            button.image = img
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        detector.delay = holdDelay
        detector.onBegin = { [weak self] in
            guard let app = NSWorkspace.shared.frontmostApplication else { return }
            self?.store.refresh(app.processIdentifier)
        }
        detector.onTrigger = { [weak self] in self?.present() }
        detector.onEnd = { [weak self] in self?.overlay.hide() }

        store.onUpdate = { [weak self] pid in
            guard let self, self.overlay.isVisible, let app = self.currentApp,
                  app.processIdentifier == pid else { return }
            self.overlay.update(self.content(for: app))
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.detector.reset()
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.store.clear()
        }

        startWhenTrusted(prompt: true)
    }

    // MARK: - Permission

    private func startWhenTrusted(prompt: Bool) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts) {
            detector.start()
            return
        }
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
            guard AXIsProcessTrusted() else { return }
            t.invalidate()
            self?.permissionTimer = nil
            self?.detector.start()
        }
    }

    // MARK: - Overlay

    private func present() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        currentApp = app
        store.refresh(app.processIdentifier)
        overlay.show(content(for: app))
    }

    private func content(for app: NSRunningApplication) -> SheetContent {
        let groups = store.cached(app.processIdentifier)
        return SheetContent(appName: app.localizedName ?? "当前应用",
                            icon: app.icon,
                            groups: groups ?? [],
                            message: groups == nil ? "正在读取菜单…" : nil)
    }

    // MARK: - Status menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: "KeyPrompt — 长按 ⌘ 查看快捷键", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item("⚠︎ 授予辅助功能权限…", #selector(openAccessibility)))
            menu.addItem(.separator())
        }

        let delayItem = NSMenuItem(title: "长按时长", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for d in [0.3, 0.5, 0.7, 1.0] {
            let i = item(String(format: "%.1f 秒", d), #selector(setDelay(_:)))
            i.representedObject = d
            i.state = abs(d - holdDelay) < 0.01 ? .on : .off
            sub.addItem(i)
        }
        delayItem.submenu = sub
        menu.addItem(delayItem)

        if #available(macOS 13.0, *) {
            let login = item("登录时启动", #selector(toggleLogin))
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
        }

        menu.addItem(.separator())
        menu.addItem(item("退出", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func setDelay(_ sender: NSMenuItem) {
        if let d = sender.representedObject as? Double { holdDelay = d }
    }

    @objc private func toggleLogin() {
        guard #available(macOS 13.0, *) else { return }
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            NSLog("KeyPrompt login item: \(error)")
        }
    }

    @objc private func openAccessibility() {
        startWhenTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
