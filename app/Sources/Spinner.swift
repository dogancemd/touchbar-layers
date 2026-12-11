// A fidget spinner seen from the side, for the spinner tile.
// The spinner lies flat and the camera looks at it almost edge-on, which suits the wide, short Touch Bar.
// Drag one finger sideways to turn it with your finger; let go mid-swipe and it keeps spinning,
// slowing down on its bearing. Touch and hold to stop it. Two fingers still switch layers.

import AppKit

// Spin physics, kept apart from drawing and touch plumbing.
struct SpinnerPhysics {
    static let maxSpeed: CGFloat = 30      // rad/s; faster than this, 60 fps can't show the three arms turning
    static let timeConstant: CGFloat = 12  // s; bearing drag, exponential part
    static let friction: CGFloat = 0.25    // rad/s²; steady part, so it does come to rest
    static let restAfter: TimeInterval = 0.05 // a finger that hasn't moved for this long is holding the spinner still

    var angle: CGFloat = 0
    var speed: CGFloat = 0                 // rad/s; positive moves the front rim to the right
    private(set) var held = false
    private var lastMove: TimeInterval = 0
    private var fingerSpeed: CGFloat = 0

    // A finger touches the spinner: it grabs it.
    mutating func grab(at t: TimeInterval) {
        held = true
        lastMove = t
        fingerSpeed = 0
        speed = 0
    }

    // The finger moved by `radians` of rim, measured at time t.
    mutating func drag(by radians: CGFloat, at t: TimeInterval) {
        angle += radians
        let dt = t - lastMove
        if dt > 0 {
            let inst = radians / CGFloat(dt)
            // A little smoothing: Touch Bar events arrive about every 16 ms and are jittery.
            fingerSpeed = dt > SpinnerPhysics.restAfter ? inst : 0.6 * inst + 0.4 * fingerSpeed
        }
        lastMove = t
        speed = SpinnerPhysics.clamp(fingerSpeed)
    }

    // The finger lifts: the spinner keeps the finger's speed, unless the finger had stopped.
    mutating func release(at t: TimeInterval) {
        held = false
        if t - lastMove > SpinnerPhysics.restAfter { speed = 0 }
    }

    // Advance by dt seconds.
    mutating func step(_ dt: CGFloat, now t: TimeInterval) {
        if held {
            if t - lastMove > SpinnerPhysics.restAfter { fingerSpeed = 0; speed = 0 }
            return
        }
        angle += speed * dt
        speed *= exp(-dt / SpinnerPhysics.timeConstant)
        let f = SpinnerPhysics.friction * dt
        speed = abs(speed) <= f ? 0 : speed - f * (speed > 0 ? 1 : -1)
        angle = angle.truncatingRemainder(dividingBy: 2 * .pi)
    }

    var isIdle: Bool { !held && speed == 0 }

    static func clamp(_ s: CGFloat) -> CGFloat { max(-maxSpeed, min(maxSpeed, s)) }
}

final class SpinnerView: NSView {
    private let color: NSColor
    private var physics = SpinnerPhysics()
    private var finger: NSObject?
    private var fingerX: CGFloat = 0
    private var timer: Timer?
    private var lastTick: TimeInterval = 0
    private var bodyCache: (radius: CGFloat, path: CGPath)?

    // Drawing proportions, as fractions of the spinner's radius.
    private static let lobe: CGFloat = 0.34
    private static let hub: CGFloat = 0.36
    private static let arm: CGFloat = 0.2   // half the arm's width
    private static let thickness: CGFloat = 5
    private static let capHeight: CGFloat = 3

    init(color: NSColor?) {
        self.color = (color ?? NSColor(srgbRed: 0.16, green: 0.47, blue: 0.96, alpha: 1)).usingColorSpace(.sRGB) ?? .systemBlue
        super.init(frame: .zero)
        allowedTouchTypes = .direct
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 330, height: 30) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    // MARK: geometry

    private var radius: CGFloat { max(10, bounds.width / 2 - 4) }

    // Squash of the circle into an ellipse: how far the camera sits above the spinner's plane.
    private var squash: CGFloat {
        max(0.03, (bounds.height - 3 - SpinnerView.thickness - SpinnerView.capHeight) / (2 * radius))
    }

    // Moving the front rim by one point turns the spinner this much. Smaller than the true
    // radius, so a swipe across the tile flicks it round briskly.
    private var gripRadius: CGFloat { radius * 0.5 }

    // Top face centre, with the whole spinner centred in the tile.
    private var faceCenter: CGPoint {
        let r = radius, k = squash
        let total = 2 * r * k + SpinnerView.thickness + SpinnerView.capHeight
        return CGPoint(x: bounds.midX, y: (bounds.height - total) / 2 + SpinnerView.thickness + r * k)
    }

    // The flat outline seen from above: a hub and three lobes joined by arms. Built once per size.
    private func bodyPath(_ r: CGFloat) -> CGPath {
        if let c = bodyCache, c.radius == r { return c.path }
        var path = CGPath(ellipseIn: SpinnerView.circle(.zero, r * SpinnerView.hub), transform: nil)
        for c in lobeCenters(r) {
            path = path.union(CGPath(ellipseIn: SpinnerView.circle(c, r * SpinnerView.lobe), transform: nil))
            let len = hypot(c.x, c.y), n = CGPoint(x: -c.y / len * r * SpinnerView.arm, y: c.x / len * r * SpinnerView.arm)
            let arm = CGMutablePath()
            arm.addLines(between: [CGPoint(x: n.x, y: n.y), CGPoint(x: c.x + n.x, y: c.y + n.y),
                                   CGPoint(x: c.x - n.x, y: c.y - n.y), CGPoint(x: -n.x, y: -n.y)])
            arm.closeSubpath()
            path = path.union(arm)
        }
        bodyCache = (r, path)
        return path
    }

    private func lobeCenters(_ r: CGFloat) -> [CGPoint] {
        let d = r * (1 - SpinnerView.lobe)
        return (0..<3).map { i in
            let a = CGFloat(i) * 2 * .pi / 3
            return CGPoint(x: d * cos(a), y: d * sin(a))
        }
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Fast spins leave a faint trail of the last frame's positions, like a blur.
        let s = abs(physics.speed)
        if s > 8 {
            let ghosts = 3
            for j in stride(from: ghosts, through: 1, by: -1) {
                let back = physics.speed / 60 * CGFloat(j) / CGFloat(ghosts)
                ctx.saveGState()
                ctx.setAlpha(min(0.35, (s - 8) / 40) * (1 - CGFloat(j - 1) / CGFloat(ghosts)))
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                drawSpinner(ctx, angle: physics.angle - back)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }
        drawSpinner(ctx, angle: physics.angle)
    }

    private func drawSpinner(_ ctx: CGContext, angle: CGFloat) {
        let r = radius, k = squash, c = faceCenter
        // Plane → screen: turn, flatten (the far side shows higher up), move to the face centre, lift by dy.
        func place(_ dy: CGFloat) -> CGAffineTransform {
            CGAffineTransform(translationX: c.x, y: c.y + dy).scaledBy(x: 1, y: k).rotated(by: angle)
        }
        func fill(_ p: CGPath, _ dy: CGFloat, _ col: NSColor) {
            var t = place(dy)
            guard let q = p.copy(using: &t) else { return }
            ctx.addPath(q)
            ctx.setFillColor(col.cgColor)
            ctx.fillPath()
        }
        func disc(_ center: CGPoint, _ rad: CGFloat) -> CGPath { CGPath(ellipseIn: SpinnerView.circle(center, rad), transform: nil) }

        let body = bodyPath(r)
        let t = SpinnerView.thickness
        // The rim: copies of the outline stacked one point apart, darker at the bottom.
        for i in 0..<Int(t) {
            fill(body, -t + CGFloat(i), shade(color, 0.35 + 0.25 * CGFloat(i) / t))
        }
        fill(body, 0, color)
        // A bright edge on the top face.
        var top = place(0)
        if let q = body.copy(using: &top) {
            ctx.addPath(q)
            ctx.setStrokeColor(tint(color, 0.45).cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokePath()
        }

        // Steel weights in the lobes.
        let steel = NSColor(white: 0.82, alpha: 1), steelDark = NSColor(white: 0.5, alpha: 1)
        for p in lobeCenters(r) {
            fill(disc(p, r * SpinnerView.lobe * 0.66), 0, steel)
            fill(disc(p, r * SpinnerView.lobe * 0.46), 0, steelDark)
            fill(disc(p, r * SpinnerView.lobe * 0.2), 0, steel)
        }

        // The bearing and the finger cap on top of it.
        let h = r * SpinnerView.hub
        fill(disc(.zero, h * 0.82), 0, steel)
        fill(disc(.zero, h * 0.68), 0, steelDark)
        let cap = disc(.zero, h * 0.58)
        for i in 0..<Int(SpinnerView.capHeight) { fill(cap, CGFloat(i), shade(color, 0.55)) }
        fill(cap, SpinnerView.capHeight, tint(color, 0.25))
    }

    private func shade(_ c: NSColor, _ f: CGFloat) -> NSColor {
        NSColor(srgbRed: c.redComponent * f, green: c.greenComponent * f, blue: c.blueComponent * f, alpha: 1)
    }

    private func tint(_ c: NSColor, _ f: CGFloat) -> NSColor {
        c.blended(withFraction: f, of: .white) ?? c
    }

    // MARK: touches

    override func touchesBegan(with event: NSEvent) {
        guard finger == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        if event.touches(matching: .touching, in: self).count > 1 { return }
        finger = touch.identity as? NSObject
        fingerX = touch.location(in: self).x
        physics.grab(at: event.timestamp)
        start()
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = mine(event, .moved) else { return }
        // A second finger means a layer swipe: let the spinner go.
        if event.touches(matching: .touching, in: self).count > 1 { letGo(event); return }
        let x = touch.location(in: self).x
        physics.drag(by: (x - fingerX) / gripRadius, at: event.timestamp)
        fingerX = x
        needsDisplay = true
    }

    override func touchesEnded(with event: NSEvent) {
        if mine(event, .ended) != nil { letGo(event) }
    }

    override func touchesCancelled(with event: NSEvent) {
        if mine(event, .cancelled) != nil { letGo(event) }
    }

    private func mine(_ event: NSEvent, _ phase: NSTouch.Phase) -> NSTouch? {
        guard let finger else { return nil }
        return event.touches(matching: phase, in: self).first { ($0.identity as? NSObject)?.isEqual(finger) == true }
    }

    private func letGo(_ event: NSEvent) {
        finger = nil
        physics.release(at: event.timestamp)
        needsDisplay = true
    }

    // MARK: animation

    private func start() {
        guard timer == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        physics.step(CGFloat(min(now - lastTick, 0.05)), now: now)
        lastTick = now
        needsDisplay = true
        // The timer starts with the touch and runs on after a flick until the spinner is at rest.
        if physics.isIdle { stop() }
    }
}
