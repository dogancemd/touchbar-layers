// Two-finger swipe on the Touch Bar switches layers: left goes to the next one, right to the previous.
// The Touch Bar senses only sideways movement, so there is no up/down swipe.
// One finger keeps its usual job (taps, long presses, scrolling the AI strip).

import AppKit

// Gesture recognition, kept separate from the event plumbing.
struct TwoFingerSwipe {
    // How far (in points) both fingers must travel together.
    static let distance: CGFloat = 60

    struct Touch {
        let id: AnyHashable
        let x: CGFloat
        let began: Bool
        let ended: Bool
    }

    private var start: [AnyHashable: CGFloat] = [:]
    private var spent = false // fired or broken: wait until every finger lifts
    // Fingers seen touching down here. A switch rebuilds the bar while the fingers are still on it;
    // the new bar must not take that same swipe for a fresh one.
    private var known: Set<AnyHashable> = []

    // All touches of one event. Returns +1 for the next layer, -1 for the previous one.
    mutating func update(_ touches: [Touch]) -> Int? {
        for t in touches where t.began { known.insert(t.id) }
        if touches.allSatisfy(\.ended) { known = []; start = [:]; spent = false; return nil }
        let live = touches.filter { !$0.ended && known.contains($0.id) }
        if live.isEmpty { start = [:]; return nil }
        if spent { return nil }
        if live.count > 2 { spent = true; return nil }
        guard live.count == 2 else { start = [:]; return nil }
        if Set(live.map(\.id)) != Set(start.keys) {
            start = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0.x) })
            return nil
        }
        let d = live.map { $0.x - start[$0.id]! }
        // Both fingers move the same way, each at least half the distance.
        guard d[0].sign == d[1].sign, min(abs(d[0]), abs(d[1])) >= TwoFingerSwipe.distance / 2,
              abs(d[0] + d[1]) / 2 >= TwoFingerSwipe.distance else { return nil }
        spent = true
        return d[0] < 0 ? 1 : -1
    }
}

// Watches every touch on the Touch Bar. It sits on the root view of the Touch Bar window,
// above all tiles, so the two fingers may start on different tiles. It never claims the touches,
// so taps and scrolling keep working.
final class SwipeRecognizer: NSGestureRecognizer {
    static var onSwipe: ((Int) -> Void)?
    // Backup against one swipe switching twice: no second switch this soon (seconds).
    static let pause: TimeInterval = 0.5
    static var lastSwitch = Date.distantPast
    private var swipe = TwoFingerSwipe()

    // Called by every tile when it lands in a window; adds the recognizer once per window.
    static func install(in window: NSWindow?) {
        guard let root = window?.contentView, !root.gestureRecognizers.contains(where: { $0 is SwipeRecognizer }) else { return }
        let r = SwipeRecognizer(target: nil, action: nil)
        r.allowedTouchTypes = .direct
        r.delaysPrimaryMouseButtonEvents = false
        root.addGestureRecognizer(r)
    }

    override func touchesBegan(with event: NSEvent) { feed(event) }
    override func touchesMoved(with event: NSEvent) { feed(event) }
    override func touchesEnded(with event: NSEvent) { feed(event) }
    override func touchesCancelled(with event: NSEvent) { feed(event) }
    override func reset() { swipe = TwoFingerSwipe() }

    private func feed(_ event: NSEvent) {
        let touches = event.allTouches().map {
            TwoFingerSwipe.Touch(id: $0.identity as! NSObject, x: $0.location(in: nil).x,
                                 began: $0.phase == .began, ended: $0.phase == .ended || $0.phase == .cancelled)
        }
        if let step = swipe.update(touches), Date().timeIntervalSince(SwipeRecognizer.lastSwitch) > SwipeRecognizer.pause {
            SwipeRecognizer.lastSwitch = Date()
            // Switch after this touch has been delivered: the switch rebuilds the bar.
            DispatchQueue.main.async { SwipeRecognizer.onSwipe?(step) }
        }
        // Stay out of the way: once every finger is up, give up so the next touch starts fresh.
        if touches.allSatisfy(\.ended) { state = .failed }
    }
}
