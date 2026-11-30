# KeyPrompt

长按 **⌘** 弹出当前应用的快捷键速查，松开即消失。只在菜单栏留一个 ⌘ 图标，没有主界面。

- **无需适配**：通过 macOS 辅助功能 API 实时读取前台应用的菜单栏，任何 App 都能用，菜单里有的快捷键都会列出
- **轻**：纯 AppKit 原生实现，没有 Electron、WebView 或 SwiftUI。程序本体约 250 KB，实测空闲内存约 10 MB（活动监视器口径），面板用完即销毁，空闲时 CPU 为 0
- **不打扰**：面板不抢焦点，也不拦截鼠标。⌘C、⌘ 点击这类正常操作不会触发；按住 ⌘ 后只要按下其他键或点击鼠标，就会取消
- 磨砂玻璃面板，跟随系统深浅色。列数按屏幕和内容自动平衡，字号紧凑

## 构建

需要 macOS 12+ 和 Xcode Command Line Tools（`xcode-select --install`）。

```bash
./build.sh
```

```bash
open build/KeyPrompt.app
```

产物是 `build/KeyPrompt.app` 和可拖拽安装的 `build/KeyPrompt.dmg`。每次 push，GitHub Actions 都会自动构建 DMG（Actions → build → Artifacts → KeyPrompt-dmg），并在真机上截图、测量内存。

图标源文件是 `Design/AppIcon.svg`。

## 首次使用

0. 打开 DMG，把 KeyPrompt 拖进「应用程序」。因为没有 Apple 开发者签名，第一次打开前需要在终端运行 `xattr -dr com.apple.quarantine /Applications/KeyPrompt.app`，或者双击后到「系统设置 → 隐私与安全性」点「仍要打开」
1. 启动后系统会请求 **辅助功能** 权限，在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 KeyPrompt。授权后自动生效，无需重启
2. 在任意应用里长按 ⌘（默认 0.5 秒）

> 自行构建的 App 使用 ad-hoc 签名，**每次重新构建签名都会变化**，需要在辅助功能列表里先移除旧的 KeyPrompt，再重新勾选。

菜单栏图标里可以调整长按时长（0.3 / 0.5 / 0.7 / 1.0 秒），也可以设置登录时启动（macOS 13+）。

## 已知限制

- 只能显示应用 **菜单栏里** 的快捷键；没有放进菜单的快捷键（比如某些编辑器的内部按键绑定）读不到
- 按住 ⌘ 进行 ⌘Tab 切换时，如果停留超过设定时长，面板可能会出现，松开后即消失

## 结构

```
Sources/
  main.swift          入口（accessory 模式，无 Dock 图标）
  AppDelegate.swift   菜单栏图标、设置、权限、缓存
  HoldDetector.swift  ⌘ 长按检测
  MenuReader.swift    通过 AX API 读取菜单快捷键
  Overlay.swift       不抢焦点的玻璃面板
  SheetView.swift     单视图绘制的速查表（分栏排版）
```
