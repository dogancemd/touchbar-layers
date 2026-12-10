// Limit indicator: reads the Node collector's cache (~/Library/Caches/touchbar-layers/quota.json).
// Same rules as lib/quota-core.mjs: color by remaining amount, ~ and gray for stale data,
// N/A if there is no data. Never show 100% in place of missing data.

import AppKit

struct QuotaWindow: Decodable {
    let id: String
    let label: String
    let minutes: Double?
    let remainingPercent: Double
    let resetsAt: String?
}

struct QuotaProvider: Decodable {
    let windows: [QuotaWindow]?
    let fetchedAt: String?
    let error: String?
}

struct QuotaCache: Decodable {
    let providers: [String: QuotaProvider]?
}

enum QuotaLogic {
    // Only data older than 30 minutes counts as stale. A one-off polling error doesn't gray out the tile:
    // we show the last known value while it isn't too old (owner's request, 2026-12-09).
    static let staleAfter: TimeInterval = 30 * 60

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let isoPlain = ISO8601DateFormatter()
    static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? isoPlain.date(from: $0) } }

    static func load() -> QuotaCache? {
        guard let d = try? Data(contentsOf: Paths.quota) else { return nil }
        return try? JSONDecoder().decode(QuotaCache.self, from: d)
    }

    static func isStale(_ p: QuotaProvider?, now: Date = Date()) -> Bool {
        guard let p, let w = p.windows, !w.isEmpty, let f = date(p.fetchedAt) else { return true }
        return now.timeIntervalSince(f) > staleAfter
    }

    // Thresholds from the spec: >60 green, 30–60 yellow, 10–30 orange, <10 red.
    static func color(remaining r: Double?) -> NSColor {
        guard let r else { return .systemGray }
        if r > 60 { return .systemGreen }
        if r >= 30 { return .systemYellow }
        if r >= 10 { return .systemOrange }
        return .systemRed
    }

    static func duration(_ t: TimeInterval?) -> String {
        guard let t else { return "—" }
        if t <= 0 { return "0m" }
        let total = Int((t / 60).rounded(.up))
        let d = total / 1440, h = (total % 1440) / 60, m = total % 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(String(format: "%02d", m))m" : "\(h)h" }
        return "\(m)m"
    }
}

// Remaining-amount bar.
final class BarView: NSView {
    var fraction: CGFloat = 0 { didSet { if oldValue != fraction { needsDisplay = true } } }
    var fill: NSColor = .systemGreen { didSet { if oldValue != fill { needsDisplay = true } } }

    override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 6) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0, dy: (bounds.height - 6) / 2)
        NSColor(white: 1, alpha: 0.16).setFill()
        NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
        var f = r
        f.size.width = max(0, min(1, fraction)) * r.width
        if f.width > 0 {
            fill.setFill()
            NSBezierPath(roundedRect: f, xRadius: 3, yRadius: 3).fill()
        }
    }
}

// One limit window: "7d  23%  ▬▬▬  1d 15h".
final class WindowView: NSStackView {
    let label = NSTextField(labelWithString: "")
    let percent = NSTextField(labelWithString: "")
    let bar = BarView()
    let reset = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 5
        alignment = .centerY
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = NSColor(white: 1, alpha: 0.55)
        percent.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        reset.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        reset.textColor = NSColor(white: 1, alpha: 0.6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.widthAnchor.constraint(equalToConstant: 44).isActive = true
        bar.heightAnchor.constraint(equalToConstant: 20).isActive = true
        [label, percent, bar, reset].forEach { addArrangedSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func setIfChanged(_ f: NSTextField, _ s: String) { if f.stringValue != s { f.stringValue = s } }

    func update(_ w: QuotaWindow, stale: Bool, now: Date) {
        let resetAt = QuotaLogic.date(w.resetsAt)
        let expired = resetAt.map { $0 <= now } ?? false
        let dim = stale || expired
        let c = dim ? NSColor.systemGray : QuotaLogic.color(remaining: w.remainingPercent)
        setIfChanged(label, w.label)
        setIfChanged(percent, "\(dim ? "~" : "")\(Int(w.remainingPercent.rounded()))%")
        if percent.textColor != c { percent.textColor = c }
        bar.fraction = CGFloat(w.remainingPercent / 100)
        bar.fill = c
        setIfChanged(reset, expired ? "—" : QuotaLogic.duration(resetAt.map { $0.timeIntervalSince(now) }))
    }
}

// All windows of one provider. Updated in place without re-creating views, so no flicker.
final class QuotaView: NSStackView {
    let provider: String
    private var rows: [WindowView] = []
    private let na = NSTextField(labelWithString: "N/A")

    init(provider: String) {
        self.provider = provider
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 14
        alignment = .centerY
        na.font = .systemFont(ofSize: 15, weight: .semibold)
        na.textColor = .systemGray
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(_ cache: QuotaCache?, now: Date = Date()) {
        let p = cache?.providers?[provider]
        let wins = p?.windows ?? []
        if wins.isEmpty {
            if rows.count > 0 || na.superview == nil {
                rows.forEach { $0.removeFromSuperview() }
                rows = []
                addArrangedSubview(na)
            }
            return
        }
        if na.superview != nil { na.removeFromSuperview() }
        while rows.count < wins.count { let r = WindowView(); rows.append(r); addArrangedSubview(r) }
        while rows.count > wins.count { rows.removeLast().removeFromSuperview() }
        let stale = QuotaLogic.isStale(p, now: now)
        for (r, w) in zip(rows, wins) { r.update(w, stale: stale, now: now) }
    }
}
