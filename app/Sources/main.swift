// TouchBar Layers: Touch Bar rendering adapter.
// Draws the selected profile over the system Touch Bar. The Native profile removes
// our panel, handing the Touch Bar back to the system and the active app.
//
// The profile is changed externally: tbl-switch.sh writes state.json and posts the Darwin notification
// com.touchbarlayers.profile-changed. macOS itself handles Fn (Quick Actions).

import AppKit
import notify

// Item wrapper: tap and long-press actions from the configuration.
final class TapView: NSView {
    let onTap: ActionConfig?
    let onLong: ActionConfig?

    init(content: NSView, onTap: ActionConfig?, onLong: ActionConfig?) {
        self.onTap = onTap
        self.onLong = onLong
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 30),
        ])
        if onTap != nil {
            let g = NSClickGestureRecognizer(target: self, action: #selector(tap))
            g.allowedTouchTypes = .direct
            addGestureRecognizer(g)
        }
        if onLong != nil {
            let g = NSPressGestureRecognizer(target: self, action: #selector(long(_:)))
            g.allowedTouchTypes = .direct
            g.minimumPressDuration = 0.6
            addGestureRecognizer(g)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        SwipeRecognizer.install(in: window)
    }

    @objc func tap() { Actions.run(onTap) }
    @objc func long(_ g: NSPressGestureRecognizer) { if g.state == .began { Actions.run(onLong) } }
}

final class App: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    static let trayId = "com.touchbarlayers.tray"
    let notifyName = "com.touchbarlayers.profile-changed"
    let placement = Int(ProcessInfo.processInfo.environment["TBL_PLACEMENT"] ?? "") ?? 1

    var config = Config(defaultProfile: "a", profiles: [])
    var active = "a"
    var bar: NSTouchBar?
    var trayItem: NSCustomTouchBarItem?
    var statusItem: NSStatusItem?
    var notifyToken: Int32 = 0
    var quotaViews: [QuotaView] = []
    var valueViews: [ValueView] = []
    var clockViews: [ClockView] = []
    var vpnViews: [VPNView] = []
    var batteryViews: [BatteryView] = []
    var diskViews: [DiskView] = []
    var weatherIcons: [WeatherIconView] = []
    var fastTick: Timer?
    var location: LocationTracker?
    var hotkeys: LayerHotkeys?
    var quotaWatch: DispatchSourceFileSystemObject?
    var tick: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        guard PrivateTB.available else { log("private Touch Bar API not available"); NSApp.terminate(nil); return }
        loadConfig()
        active = readState() ?? config.defaultProfile
        setupStatusItem()
        setupTray()

        notify_register_dispatch(notifyName, &notifyToken, DispatchQueue.main) { [weak self] _ in self?.reloadState() }
        NotificationCenter.default.addObserver(forName: .tblSwitchProfile, object: nil, queue: .main) { [weak self] n in
            guard let self, let id = n.object as? String else { return }
            self.select(id)
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.didWakeNotification, object: nil)
        // Request fresh data right after sleep, before the old data turns gray.
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Actions.run(ActionConfig(action: "refreshQuota", app: nil, url: nil, profile: nil))
        }
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reapply), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        watchQuota()
        // Every 30 s, recompute "time until reset" and staleness (no redraw if nothing changed).
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refreshQuota(); self?.refreshMonitorData() }
        // Time, VPN, battery: every 5 s.
        fastTick = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshLocal() }
        ensureFnSelectorInAllModes()
        if LocationTracker.enabledInSettings() { location = LocationTracker(); location?.start() }

        // ⌘ + L + N: the Nth layer from the configuration.
        hotkeys = LayerHotkeys { [weak self] n in
            guard let self else { return }
            self.loadConfig() // count layers in the current file, not the one read at launch
            guard n <= self.config.profiles.count else { return }
            self.select(self.config.profiles[n - 1].id)
        }
        hotkeys?.start()

        // Two-finger swipe on the Touch Bar: step through the layers we draw. Native layers are
        // skipped: they hand the Touch Bar back to macOS, so no swipe could bring you back.
        SwipeRecognizer.onSwipe = { [weak self] step in self?.step(step) }

        apply()
        log("started, profile=\(active)")
    }

    // MARK: config and state

    func loadConfig() {
        do {
            config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: Paths.config))
        } catch {
            // A file caught mid-edit must not wipe the layers already loaded.
            guard config.profiles.isEmpty else { log("config load failed: \(error.localizedDescription); keeping the previous one"); return }
            log("config load failed: \(error.localizedDescription); using built-in")
            config = Config(defaultProfile: "a", profiles: [
                ProfileConfig(id: "native", name: "Native", native: true, systemMode: nil, items: nil),
            ])
        }
    }

    func profile(_ id: String) -> ProfileConfig? { config.profiles.first { $0.id == id } }

    func readState() -> String? {
        guard let d = try? Data(contentsOf: Paths.state),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let p = o["activeProfile"] as? String, profile(p) != nil else { return nil }
        return p
    }

    func writeState() {
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        let o: [String: Any] = ["activeProfile": active, "restoreLastProfileOnStartup": true]
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]) {
            try? d.write(to: Paths.state, options: .atomic)
        }
    }

    func reloadState() {
        loadConfig()
        active = readState() ?? active
        log("switch request -> \(active)")
        apply()
    }

    // Every switch rereads profiles.json, so edits show up on the next switch however it is made
    // (⌘ + L, swipe, menu, Fn button). The file is small, so reading it again costs nothing.
    func select(_ id: String) {
        loadConfig()
        guard profile(id) != nil else { return }
        active = id
        writeState()
        apply()
    }

    func step(_ by: Int) {
        loadConfig()
        let drawn = config.profiles.filter { $0.native != true }
        guard !drawn.isEmpty else { return }
        let i = drawn.firstIndex { $0.id == active } ?? 0
        select(drawn[((i + by) % drawn.count + drawn.count) % drawn.count].id)
    }

    @objc func reapply() {
        log("reapply (\(active))")
        apply()
    }

    // MARK: rendering

    func apply() {
        if let old = bar { PrivateTB.dismiss(old); bar = nil }
        quotaViews = []; valueViews = []; clockViews = []; vpnViews = []; batteryViews = []; diskViews = []; weatherIcons = []
        updateStatusMenu()
        let p = profile(active)
        setSystemMode(p?.native == true ? (p?.systemMode ?? "app") : "app")
        guard let p, p.native != true else {
            PrivateTB.setControlStripPresence(App.trayId, false)
            return
        }
        let b = NSTouchBar()
        b.delegate = self
        // The flexibleSpace type is the system flexible spacer: it pushes blocks to the edges and center.
        // Skip icons of apps that aren't on this Mac (the default layout is the same for everyone).
        b.defaultItemIdentifiers = (p.items ?? []).enumerated().compactMap { i, it in
            if !isVisible(it) { return nil }
            return it.type == "flexibleSpace" ? .flexibleSpace : NSTouchBarItem.Identifier("tbl.\(p.id).\(i)")
        }
        bar = b
        PrivateTB.setControlStripPresence(App.trayId, true)
        PrivateTB.present(b, placement: placement, trayId: App.trayId)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard let p = profile(active), let idx = id.rawValue.split(separator: ".").last.flatMap({ Int($0) }),
              let items = p.items, idx < items.count else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = makeTile(items[idx])
        return item
    }

    // One tile, with its tap and long-press actions.
    func makeTile(_ cfg: ItemConfig) -> NSView {
        let content: NSView
        switch cfg.type ?? "text" {
        case "scroll":
            content = makeScroll(cfg.items ?? [], wrap: cfg.wrap ?? true)
        case "group":
            content = makeGroup(cfg.items ?? [], align: cfg.align)
        case "appIcon":
            // With an explicit width: the icon fills the Touch Bar height (30 pt), centered in its cell; wider cells space icons farther apart.
            let side: CGFloat = cfg.width != nil ? 30 : 26
            let iv = NSImageView()
            if let path = cfg.app { iv.image = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path) } // without the alias badge
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.widthAnchor.constraint(equalToConstant: side).isActive = true
            iv.heightAnchor.constraint(equalToConstant: side).isActive = true
            if cfg.width != nil {
                let box = NSView()
                box.addSubview(iv)
                iv.centerXAnchor.constraint(equalTo: box.centerXAnchor).isActive = true
                iv.centerYAnchor.constraint(equalTo: box.centerYAnchor).isActive = true
                box.heightAnchor.constraint(equalToConstant: 30).isActive = true
                content = box
            } else {
                content = iv
            }
        case "quota":
            let qv = QuotaView(provider: cfg.provider ?? "")
            qv.update(QuotaLogic.load())
            quotaViews.append(qv)
            content = qv
        case "value":
            let v = ValueView(label: cfg.label ?? "", source: cfg.source ?? "", format: cfg.format ?? "rate")
            v.update(MonitorData.load())
            valueViews.append(v)
            content = v
        case "weatherIcon":
            let w = WeatherIconView(); w.update(MonitorData.load()); weatherIcons.append(w); content = w
        case "clock":
            let c = ClockView(); c.update(); clockViews.append(c); content = c
        case "vpn":
            let v = VPNView(); v.update(on: VPNState.isOn()); vpnViews.append(v); content = v
        case "disk":
            let dv = DiskView(); dv.update(); diskViews.append(dv); content = dv
        case "battery":
            let b = BatteryView(); b.update(); batteryViews.append(b); content = b
        case "spinner":
            content = SpinnerView(color: cfg.color.map(color))
        default:
            let label = NSTextField(labelWithString: cfg.text ?? "")
            label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
            label.textColor = color(cfg.color)
            content = label
        }
        if let w = cfg.width {
            let c = content.widthAnchor.constraint(equalToConstant: w)
            if cfg.type == "scroll" { c.priority = .defaultHigh }
            c.isActive = true
        }
        return TapView(content: content, onTap: cfg.onTap, onLong: cfg.onLongPress)
    }

    private func isVisible(_ it: ItemConfig) -> Bool {
        if it.type == "appIcon", let app = it.app, !FileManager.default.fileExists(atPath: app) { return false }
        return true
    }

    // Tiles side by side in one cell. With a width, they sit at the left, centre or right of it,
    // which keeps both sides of a layout equally wide so the middle stays centred.
    func makeGroup(_ items: [ItemConfig], align: String?) -> NSView {
        let row = NSStackView(views: items.filter { $0.type != "flexibleSpace" && isVisible($0) }.map(makeTile))
        row.orientation = .horizontal
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView()
        box.addSubview(row)
        var cs = [row.topAnchor.constraint(equalTo: box.topAnchor), row.bottomAnchor.constraint(equalTo: box.bottomAnchor),
                  row.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor),
                  row.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor)]
        switch align {
        case "right": cs.append(row.trailingAnchor.constraint(equalTo: box.trailingAnchor))
        case "center": cs.append(row.centerXAnchor.constraint(equalTo: box.centerXAnchor))
        default: cs.append(row.leadingAnchor.constraint(equalTo: box.leadingAnchor))
        }
        NSLayoutConstraint.activate(cs)
        return box
    }

    // A fixed-width strip of tiles that scrolls sideways with a finger. With wrap it goes round
    // endlessly: the tiles are built three times and WrapScrollView keeps the view on the middle copy.
    // Without it there is one copy and the strip stops at both ends.
    func makeScroll(_ items: [ItemConfig], wrap: Bool) -> NSView {
        let tiles = items.filter { $0.type != "flexibleSpace" && $0.type != "scroll" && isVisible($0) }
        let copies: [NSView] = (0..<(wrap ? 3 : 1)).map { _ in
            let row = NSStackView(views: tiles.map(makeTile))
            row.orientation = .horizontal
            row.spacing = WrapScrollView.spacing
            return row
        }
        let scroll = WrapScrollView(copies: copies)
        // Without a width in the config, take a third of the Touch Bar.
        let w = scroll.widthAnchor.constraint(equalToConstant: 330)
        w.priority = .defaultLow
        w.isActive = true
        return scroll
    }

    // MARK: limit data

    func refreshQuota() {
        guard !quotaViews.isEmpty else { return }
        let cache = QuotaLogic.load()
        quotaViews.forEach { $0.update(cache) }
    }

    func refreshMonitorData() {
        guard !valueViews.isEmpty || !weatherIcons.isEmpty else { return }
        let d = MonitorData.load()
        valueViews.forEach { $0.update(d) }
        weatherIcons.forEach { $0.update(d) }
    }

    func refreshLocal() {
        clockViews.forEach { $0.update() }
        batteryViews.forEach { $0.update() }
        diskViews.forEach { $0.update() }
        if !vpnViews.isEmpty {
            let on = VPNState.isOn()
            vpnViews.forEach { $0.update(on: on) }
        }
    }

    // MARK: standard Touch Bar modes (System profile = expanded Control Strip)

    static let tbDomain = "com.apple.touchbar.agent" as CFString

    func setSystemMode(_ mode: String) {
        let cur = CFPreferencesCopyAppValue("PresentationModeGlobal" as CFString, App.tbDomain) as? String
        guard cur != mode else { return }
        CFPreferencesSetAppValue("PresentationModeGlobal" as CFString, mode as CFString, App.tbDomain)
        CFPreferencesAppSynchronize(App.tbDomain)
        restartControlStrip()
        log("system Touch Bar mode \(cur ?? "nil") -> \(mode)")
    }

    // The Fn profile menu must open in System mode too.
    func ensureFnSelectorInAllModes() {
        var fn = (CFPreferencesCopyAppValue("PresentationModeFnModes" as CFString, App.tbDomain) as? [String: String]) ?? [:]
        var changed = false
        for m in ["app", "fullControlStrip"] where fn[m] != "workflows" { fn[m] = "workflows"; changed = true }
        guard changed else { return }
        CFPreferencesSetAppValue("PresentationModeFnModes" as CFString, fn as CFDictionary, App.tbDomain)
        CFPreferencesAppSynchronize(App.tbDomain)
        restartControlStrip()
        log("Fn modes set to workflows for app and fullControlStrip")
    }

    func restartControlStrip() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["ControlStrip"]
        try? p.run()
        p.waitUntilExit()
    }

    // The collector writes the cache atomically (rename), so watch the folder, not the file.
    func watchQuota() {
        try? FileManager.default.createDirectory(at: Paths.quotaDir, withIntermediateDirectories: true)
        let fd = open(Paths.quotaDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in self?.refreshQuota(); self?.refreshMonitorData() }
        src.setCancelHandler { close(fd) }
        src.resume()
        quotaWatch = src
    }

    // MARK: Control Strip icon and menu bar menu

    func setupTray() {
        let item = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier(App.trayId))
        item.view = NSButton(title: "TBL", target: self, action: #selector(reapply))
        trayItem = item
        PrivateTB.addTrayItem(item)
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusMenu()
    }

    func updateStatusMenu() {
        guard let si = statusItem else { return }
        si.button?.title = "TB·\(profile(active)?.name ?? active)"
        let m = NSMenu()
        for p in config.profiles {
            let it = NSMenuItem(title: p.name, action: #selector(pick(_:)), keyEquivalent: "")
            it.representedObject = p.id
            it.target = self
            it.state = p.id == active ? .on : .off
            m.addItem(it)
        }
        m.addItem(.separator())
        let q = NSMenuItem(title: Locale.current.language.languageCode?.identifier == "ru" ? "Выйти (вернуть штатный Touch Bar)" : "Quit (restore the standard Touch Bar)", action: #selector(quit), keyEquivalent: "q")
        q.target = self
        m.addItem(q)
        si.menu = m
    }

    @objc func pick(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { select(id) }
    }

    @objc func quit() {
        setSystemMode("app")
        if let b = bar { PrivateTB.dismiss(b) }
        if let t = trayItem { PrivateTB.removeTrayItem(t) }
        PrivateTB.setControlStripPresence(App.trayId, false)
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        if let b = bar { PrivateTB.dismiss(b) }
        PrivateTB.setControlStripPresence(App.trayId, false)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
