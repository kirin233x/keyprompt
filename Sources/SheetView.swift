import AppKit

struct SheetContent {
    var appName: String
    var icon: NSImage?
    var groups: [ShortcutGroup]
    var message: String?

    var total: Int { groups.reduce(0) { $0 + $1.items.count } }
    static let empty = SheetContent(appName: "", icon: nil, groups: [], message: nil)
}

/// Draws the whole cheat sheet in a single view: no subview tree, minimal memory.
final class SheetView: NSView {
    private enum Row { case header(String), item(Shortcut), gap, more(Int) }

    private struct Metrics {
        let row, header, gap, font: CGFloat
    }
    private static let regular = Metrics(row: 22, header: 26, gap: 14, font: 13)
    private static let compact = Metrics(row: 19, header: 23, gap: 10, font: 12)

    var cornerRadius: CGFloat = 18
    private let pad: CGFloat = 26
    private let colW: CGFloat = 250
    private let gutter: CGFloat = 34
    private let headerH: CGFloat = 62
    private let minW: CGFloat = 380

    private var content = SheetContent.empty
    private var columns: [[Row]] = []
    private var m = SheetView.regular

    override var isFlipped: Bool { true }

    func clear() {
        content = .empty
        columns = []
    }

    /// Lays out content and returns the panel size it wants.
    func set(_ c: SheetContent, maxSize: NSSize) -> NSSize {
        content = c
        needsDisplay = true
        m = Self.regular
        if c.message != nil || c.groups.isEmpty {
            columns = []
            return NSSize(width: minW, height: headerH + 70)
        }

        let maxH = maxSize.height - headerH - pad
        let maxCols = max(1, Int((maxSize.width - pad * 2 + gutter) / (colW + gutter)))
        var result: [[Row]]?

        for metrics in [Self.regular, Self.compact] {
            m = metrics
            let full = pack(maxH)
            guard full.count <= maxCols else { continue }
            // Prefer a landscape sheet: spread into more columns when it is tall.
            let total = totalHeight()
            let n = min(maxCols, max(full.count, Int(ceil(total / 420))))
            // Smallest column height that still fits into n columns → balanced columns.
            var hi = maxH
            var lo = min(hi, total / CGFloat(n)) - 1
            for _ in 0..<16 {
                let mid = (lo + hi) / 2
                if pack(mid).count <= n { hi = mid } else { lo = mid }
            }
            result = pack(hi)
            break
        }
        columns = result ?? truncate(pack(maxH), maxCols: maxCols, limit: maxH)

        let colH = columns.map(height).max() ?? 0
        let n = CGFloat(columns.count)
        let w = pad * 2 + n * colW + (n - 1) * gutter
        return NSSize(width: max(w, minW), height: headerH + colH + pad - 4)
    }

    // MARK: - Layout

    private func height(_ rows: [Row]) -> CGFloat {
        rows.reduce(0) { $0 + h($1) }
    }

    private func h(_ r: Row) -> CGFloat {
        switch r {
        case .header: return m.header
        case .item, .more: return m.row
        case .gap: return m.gap
        }
    }

    private func totalHeight() -> CGFloat {
        let g = content.groups
        return g.reduce(0) { $0 + m.header + CGFloat($1.items.count) * m.row } + CGFloat(max(0, g.count - 1)) * m.gap
    }

    private func pack(_ limit: CGFloat) -> [[Row]] {
        var cols: [[Row]] = [[]]
        var y: CGFloat = 0
        func push(_ r: Row) { cols[cols.count - 1].append(r); y += h(r) }
        func newColumn() { cols.append([]); y = 0 }

        for g in content.groups {
            // Never strand a header at the bottom of a column.
            let lead = m.header + m.row * CGFloat(min(g.items.count, 2))
            if y > 0 && y + m.gap + lead > limit { newColumn() }
            if y > 0 { push(.gap) }
            push(.header(g.title))
            for item in g.items {
                if y + m.row > limit && y > m.header {
                    newColumn()
                    push(.header(g.title))
                }
                push(.item(item))
            }
        }
        return cols
    }

    private func truncate(_ cols: [[Row]], maxCols: Int, limit: CGFloat) -> [[Row]] {
        guard cols.count > maxCols else { return cols }
        var kept = Array(cols.prefix(maxCols))
        var dropped = cols.dropFirst(maxCols).joined().reduce(0) { n, r in
            if case .item = r { return n + 1 }
            return n
        }
        var last = kept[kept.count - 1]
        while !last.isEmpty && height(last) + m.row > limit {
            if case .item = last.removeLast() { dropped += 1 }
        }
        last.append(.more(dropped))
        kept[kept.count - 1] = last
        return kept
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Hairline border gives the glass a crisp edge.
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: cornerRadius - 0.5, yRadius: cornerRadius - 0.5)
        edge.lineWidth = 1
        (dark ? NSColor.white.withAlphaComponent(0.13) : NSColor.black.withAlphaComponent(0.07)).setStroke()
        edge.stroke()

        drawHeader()

        if let msg = content.message ?? (content.groups.isEmpty ? "这个应用没有可显示的菜单快捷键" : nil) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let s = msg as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2,
                               y: headerH + (bounds.height - headerH - sz.height) / 2 - 6), withAttributes: attrs)
            return
        }

        for (i, col) in columns.enumerated() {
            let x = pad + CGFloat(i) * (colW + gutter)
            var y = headerH
            for row in col {
                draw(row, x: x, y: y)
                y += h(row)
            }
        }
    }

    private func drawHeader() {
        var x = pad
        let midY: CGFloat = 32
        if let icon = content.icon {
            icon.draw(in: NSRect(x: pad - 2, y: midY - 13, width: 26, height: 26),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += 32
        }
        let name: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        let ns = content.appName as NSString
        let nsz = ns.size(withAttributes: name)
        ns.draw(at: NSPoint(x: x, y: midY - nsz.height / 2), withAttributes: name)

        if content.total > 0 {
            let meta: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
            let ms = "\(content.total) 个快捷键" as NSString
            let msz = ms.size(withAttributes: meta)
            ms.draw(at: NSPoint(x: bounds.width - pad - msz.width, y: midY - msz.height / 2), withAttributes: meta)
        }

        NSColor.separatorColor.setFill()
        NSRect(x: pad, y: headerH - 14, width: bounds.width - pad * 2, height: 1).fill()
    }

    private func draw(_ row: Row, x: CGFloat, y: CGFloat) {
        switch row {
        case .gap:
            break

        case .header(let title):
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: m.font - 1.5, weight: .semibold),
                .foregroundColor: NSColor.controlAccentColor,
                .kern: 0.6,
            ]
            let s = title.uppercased() as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: x, y: y + m.header - sz.height - 5), withAttributes: attrs)

        case .more(let n):
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: m.font - 1),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
            ("还有 \(n) 项未显示" as NSString).draw(at: NSPoint(x: x, y: y + 3), withAttributes: attrs)

        case .item(let s):
            let alpha: CGFloat = s.enabled ? 1 : 0.4
            let keysW = drawKeys(s, right: x + colW, y: y, alpha: alpha)

            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: m.font),
                .foregroundColor: NSColor.labelColor.withAlphaComponent(0.86 * alpha),
                .paragraphStyle: para,
            ]
            let lineH = ceil(NSFont.systemFont(ofSize: m.font).boundingRectForFont.height)
            let rect = NSRect(x: x, y: y + (m.row - lineH) / 2, width: colW - keysW - 12, height: lineH)
            (s.title as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                       attributes: attrs)
        }
    }

    /// Right-aligned: modifiers in light fixed-width cells, then the key in medium weight.
    private func drawKeys(_ s: Shortcut, right: CGFloat, y: CGFloat, alpha: CGFloat) -> CGFloat {
        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: m.font, weight: .medium),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(alpha),
        ]
        let modAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: m.font - 1, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.9 * alpha),
        ]

        let key = s.key as NSString
        let ksz = key.size(withAttributes: keyAttrs)
        let keyW = max(ksz.width, m.font + 2)
        var x = right - keyW
        key.draw(at: NSPoint(x: x + (keyW - ksz.width) / 2, y: y + (m.row - ksz.height) / 2), withAttributes: keyAttrs)

        x -= 3
        let cell = m.font + 1
        for ch in s.modifiers.reversed() {
            let g = String(ch) as NSString
            let gsz = g.size(withAttributes: modAttrs)
            x -= cell
            g.draw(at: NSPoint(x: x + (cell - gsz.width) / 2, y: y + (m.row - gsz.height) / 2), withAttributes: modAttrs)
        }
        return right - x
    }
}
