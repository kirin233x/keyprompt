import AppKit
import ApplicationServices

struct Shortcut {
    let title: String
    let modifiers: String   // e.g. "⌃⌥⇧⌘", drawn in fixed order
    let key: String         // e.g. "S", "↩", "F5"
    let enabled: Bool
}

struct ShortcutGroup {
    let title: String
    let items: [Shortcut]
}

/// Reads keyboard shortcuts from another app's menu bar via the Accessibility API.
enum MenuReader {
    // Index constants into `attributes`.
    private static let iRole = 0, iTitle = 1, iEnabled = 2, iChar = 3, iMods = 4, iGlyph = 5, iVKey = 6, iChildren = 7
    private static let attributes = [
        kAXRoleAttribute, kAXTitleAttribute, kAXEnabledAttribute,
        kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute,
        kAXMenuItemCmdGlyphAttribute, kAXMenuItemCmdVirtualKeyAttribute,
        kAXChildrenAttribute,
    ] as CFArray

    static func read(pid: pid_t) -> [ShortcutGroup] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.8)

        var barRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &barRef) == .success,
              let barObj = barRef, CFGetTypeID(barObj) == AXUIElementGetTypeID() else { return [] }
        let bar = barObj as! AXUIElement

        var kidsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &kidsRef) == .success,
              let tops = kidsRef as? [AXUIElement] else { return [] }

        var groups: [ShortcutGroup] = []
        var seen = Set<String>()
        // Index 0 is the Apple menu — system-wide items, skip it.
        for top in tops.dropFirst() {
            guard let v = values(top) else { continue }
            let title = (v[iTitle] as? String) ?? ""
            var items: [Shortcut] = []
            walk(v[iChildren] as? [AXUIElement] ?? [], depth: 0, into: &items, seen: &seen)
            if !items.isEmpty { groups.append(ShortcutGroup(title: title, items: items)) }
        }
        return groups
    }

    private static func walk(_ elements: [AXUIElement], depth: Int,
                             into items: inout [Shortcut], seen: inout Set<String>) {
        guard depth < 5 else { return }
        for el in elements {
            guard let v = values(el) else { continue }
            let role = v[iRole] as? String
            if role == (kAXMenuItemRole as String) {
                let title = ((v[iTitle] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty,
                   let combo = format(char: v[iChar] as? String, mods: v[iMods] as? Int,
                                      glyph: v[iGlyph] as? Int, vkey: v[iVKey] as? Int) {
                    let id = combo.mods + combo.key
                    if !seen.contains(id) {
                        seen.insert(id)
                        items.append(Shortcut(title: title, modifiers: combo.mods, key: combo.key,
                                              enabled: (v[iEnabled] as? Bool) ?? true))
                    }
                }
            }
            if let kids = v[iChildren] as? [AXUIElement], !kids.isEmpty {
                walk(kids, depth: depth + 1, into: &items, seen: &seen)
            }
        }
    }

    /// One IPC round-trip per element instead of eight.
    private static func values(_ el: AXUIElement) -> [Any?]? {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, attributes, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let arr = out as? [AnyObject] else { return nil }
        return arr.map { v -> Any? in
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        }
    }

    // MARK: - Formatting

    static func format(char: String?, mods: Int?, glyph: Int?, vkey: Int?) -> (mods: String, key: String)? {
        var key: String?
        if let g = glyph, g > 0 { key = glyphs[g] }
        if key == nil, let c = char, let s = c.unicodeScalars.first { key = charKey(s, c) }
        if key == nil, (char ?? "").isEmpty, let k = vkey { key = vkeys[k] }
        guard let key, !key.isEmpty else { return nil }

        let m = mods ?? 0
        var s = ""
        if m & 4 != 0 { s += "⌃" }
        if m & 2 != 0 { s += "⌥" }
        if m & 1 != 0 { s += "⇧" }
        if m & 8 == 0 { s += "⌘" }
        return (s, key)
    }

    private static func charKey(_ s: Unicode.Scalar, _ c: String) -> String? {
        switch s.value {
        case 0x08, 0x7F: return "⌫"
        case 0x09: return "⇥"
        case 0x03, 0x0D: return "↩"
        case 0x1B: return "⎋"
        case 0x20: return "Space"
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF71A: return "F\(s.value - 0xF703)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        case 0xE000...0xF8FF: return nil   // other private-use function keys
        default:
            let t = c.trimmingCharacters(in: .controlCharacters)
            return t.isEmpty ? nil : t.uppercased()
        }
    }

    // Carbon kMenu*Glyph values (Menus.h)
    private static let glyphs: [Int: String] = [
        0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "Space", 0x0A: "⌦", 0x0B: "↩", 0x0C: "↩", 0x0D: "↩",
        0x10: "↓", 0x17: "⌫", 0x18: "←", 0x19: "↑", 0x1A: "→", 0x1B: "⎋", 0x1C: "⌧",
        0x62: "⇞", 0x63: "⇪", 0x64: "←", 0x65: "→", 0x66: "↖", 0x67: "?⃝", 0x68: "↑", 0x69: "↘",
        0x6A: "↓", 0x6B: "⇟", 0x6F: "F1", 0x70: "F2", 0x71: "F3", 0x72: "F4", 0x73: "F5", 0x74: "F6",
        0x75: "F7", 0x76: "F8", 0x77: "F9", 0x78: "F10", 0x79: "F11", 0x7A: "F12",
        0x87: "F13", 0x88: "F14", 0x89: "F15", 0x8C: "⏏",
    ]

    // Virtual key codes for non-character keys only (kVK_*)
    private static let vkeys: [Int: String] = [
        0x24: "↩", 0x30: "⇥", 0x31: "Space", 0x33: "⌫", 0x35: "⎋", 0x4C: "⌤", 0x75: "⌦",
        0x73: "↖", 0x77: "↘", 0x74: "⇞", 0x79: "⇟", 0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
    ]
}
