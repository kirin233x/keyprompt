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
    private var iconCache: (pid: pid_t, image: NSImage?)?

    private static let delayKey = "holdDelay"
    private var holdDelay: TimeInterval {
        get { (UserDefaults.standard.object(forKey: Self.delayKey) as? Double) ?? 0.5 }
        set { UserDefaults.standard.set(newValue, forKey: Self.delayKey); detector.delay = newValue; restartDetector() }
    }

    private static let triggerKey = "trigger"
    private var trigger: Trigger {
        get { Trigger(rawValue: UserDefaults.standard.string(forKey: Self.triggerKey) ?? "") ?? .escape }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.triggerKey); detector.trigger = newValue; restartDetector() }
    }

    private func restartDetector() {
        if AXIsProcessTrusted() && permissionTimer == nil { detector.start() }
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
        detector.trigger = trigger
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

        if ProcessInfo.processInfo.environment["KEYPROMPT_DEMO"] != nil {
            runDemo()
        } else {
            startWhenTrusted(prompt: true)
        }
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
                            icon: thumbnail(for: app),
                            groups: groups ?? [],
                            message: groups == nil ? "正在读取菜单…" : nil)
    }

    /// A 26pt bitmap of the app icon. Avoids `NSRunningApplication.icon`, which
    /// decodes and keeps every representation up to 1024px for the app's lifetime.
    private func thumbnail(for app: NSRunningApplication) -> NSImage? {
        if let c = iconCache, c.pid == app.processIdentifier { return c.image }
        var image: NSImage?
        if let url = app.bundleURL ?? app.executableURL {
            let src = NSWorkspace.shared.icon(forFile: url.path)
            let pt: CGFloat = 26
            let px = Int(pt * (NSScreen.main?.backingScaleFactor ?? 2))
            if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                rep.size = NSSize(width: pt, height: pt)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                src.draw(in: NSRect(x: 0, y: 0, width: pt, height: pt))
                NSGraphicsContext.restoreGraphicsState()
                let img = NSImage(size: rep.size)
                img.addRepresentation(rep)
                image = img
            }
        }
        iconCache = (app.processIdentifier, image)
        return image
    }

    // MARK: - Demo (used by CI to screenshot the panel and measure memory)

    private func runDemo() {
        let finder = NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        func s(_ t: String, _ m: String, _ k: String, _ on: Bool = true) -> Shortcut {
            Shortcut(title: t, modifiers: m, key: k, enabled: on)
        }
        let groups = [
            ShortcutGroup(title: "文件", items: [
                s("新建 Finder 窗口", "⌘", "N"), s("新建文件夹", "⇧⌘", "N"), s("新建标签页", "⌘", "T"),
                s("打开", "⌘", "O"), s("关闭窗口", "⌘", "W"), s("显示简介", "⌘", "I"),
                s("复制", "⌘", "D", false), s("制作替身", "⌃⌘", "A", false), s("在访达中显示", "⌘", "R", false),
                s("移到废纸篓", "⌘", "⌫", false), s("查找", "⌘", "F"),
            ]),
            ShortcutGroup(title: "编辑", items: [
                s("撤销", "⌘", "Z"), s("重做", "⇧⌘", "Z"), s("剪切", "⌘", "X", false), s("拷贝", "⌘", "C", false),
                s("粘贴", "⌘", "V"), s("全选", "⌘", "A"), s("显示剪贴板", "", "", true),
                s("表情与符号", "⌃⌘", "Space"),
            ].filter { !$0.key.isEmpty }),
            ShortcutGroup(title: "显示", items: [
                s("为图标", "⌘", "1"), s("为列表", "⌘", "2"), s("为分栏", "⌘", "3"), s("为画廊", "⌘", "4"),
                s("隐藏边栏", "⌃⌘", "S"), s("显示预览", "⇧⌘", "P"), s("隐藏工具栏", "⌥⌘", "T"),
                s("显示路径栏", "⌥⌘", "P"), s("显示状态栏", "⌘", "/"), s("查看显示选项", "⌘", "J"),
                s("进入全屏幕", "⌃⌘", "F"),
            ]),
            ShortcutGroup(title: "前往", items: [
                s("返回", "⌘", "["), s("前进", "⌘", "]"), s("上层文件夹", "⌘", "↑"), s("最近使用", "⇧⌘", "F"),
                s("文稿", "⇧⌘", "O"), s("桌面", "⇧⌘", "D"), s("下载", "⌥⌘", "L"), s("个人", "⇧⌘", "H"),
                s("电脑", "⇧⌘", "C"), s("隔空投送", "⇧⌘", "R"), s("应用程序", "⇧⌘", "A"),
                s("实用工具", "⇧⌘", "U"), s("前往文件夹…", "⇧⌘", "G"), s("连接服务器…", "⌘", "K"),
            ]),
            ShortcutGroup(title: "窗口", items: [
                s("最小化", "⌘", "M"), s("显示上一个标签页", "⌃⇧", "⇥"), s("显示下一个标签页", "⌃", "⇥"),
            ]),
        ]
        let content = SheetContent(appName: "访达", icon: finder, groups: groups, message: nil)
        func signal(_ s: String) { print(s); fflush(stdout) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.overlay.show(content)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { signal("DEMO-SHOWN") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            self?.overlay.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { signal("DEMO-HIDDEN") }
        }
    }

    // MARK: - Status menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: "KeyPrompt — \(trigger.title) 查看快捷键", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            menu.addItem(item("⚠︎ 授予辅助功能权限…", #selector(openAccessibility)))
            menu.addItem(.separator())
        }

        let triggerItem = NSMenuItem(title: "触发方式", action: nil, keyEquivalent: "")
        let tsub = NSMenu()
        for t in Trigger.allCases {
            let i = item(t.title, #selector(setTrigger(_:)))
            i.representedObject = t.rawValue
            i.state = t == trigger ? .on : .off
            tsub.addItem(i)
        }
        triggerItem.submenu = tsub
        menu.addItem(triggerItem)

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

    @objc private func setTrigger(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let t = Trigger(rawValue: raw) { trigger = t }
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
