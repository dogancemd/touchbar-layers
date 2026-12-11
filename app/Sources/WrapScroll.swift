// Endless sideways scrolling for the scroll tile.
// The document holds three identical copies of the tiles. Whenever the view drifts into the
// first or last copy it jumps by exactly one copy width, which looks the same, so the strip
// never reaches an end. If one copy fits in the strip, the extra copies are hidden and nothing scrolls.
// Given a single copy, it is a plain strip that stops at both ends.

import AppKit

final class WrapScrollView: NSScrollView {
    static let spacing: CGFloat = 4
    private let copies: [NSView]
    private var wrapping = false
    private var placed = false

    init(copies: [NSView]) {
        precondition(copies.count == 3 || copies.count == 1)
        self.copies = copies
        super.init(frame: .zero)
        let stack = NSStackView(views: copies)
        stack.orientation = .horizontal
        stack.spacing = WrapScrollView.spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        documentView = stack
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.heightAnchor.constraint(equalTo: contentView.heightAnchor),
            heightAnchor.constraint(equalToConstant: 30),
        ])
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(wrap), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    // Width of one copy plus the gap to the next one.
    private var period: CGFloat { copies[1].frame.minX - copies[0].frame.minX }
    private var wraps: Bool { copies.count == 3 }

    override func layout() {
        super.layout()
        guard wraps else { return }
        // Values change width as they update, so check on every layout.
        let fits = copies[0].fittingSize.width <= contentView.bounds.width
        if copies[1].isHidden != fits {
            copies[1].isHidden = fits
            copies[2].isHidden = fits
            placed = false
        }
        if fits {
            if contentView.bounds.origin.x != 0 { move(to: 0) }
        } else if !placed, period > 0 {
            placed = true
            move(to: period)
        }
    }

    @objc private func wrap() {
        guard wraps, !wrapping, !copies[1].isHidden else { return }
        let p = period
        guard p > 0 else { return }
        let x = contentView.bounds.origin.x
        if x < p * 0.5 { move(to: x + p) } else if x > p * 1.5 { move(to: x - p) }
    }

    private func move(to x: CGFloat) {
        wrapping = true
        contentView.scroll(to: NSPoint(x: x, y: contentView.bounds.origin.y))
        reflectScrolledClipView(contentView)
        wrapping = false
    }
}
