// Declarative profile configuration (config/profiles.json) and shared utilities.

import AppKit

struct ActionConfig: Decodable {
    let action: String        // launchApp | openURL | refreshQuota | switchProfile
    let app: String?          // path to the .app or the app name
    let url: String?
    let profile: String?
}

struct ItemConfig: Decodable {
    let type: String?         // text (default) | appIcon | quota | value | scroll | group | spinner | …
    let text: String?
    let color: String?        // "R,G,B" 0–255 (text colour; body colour for spinner)
    let width: Double?
    let app: String?          // for appIcon: path to the .app
    let provider: String?     // for quota: codex | claude | antigravity
    let label: String?        // for value: caption
    let source: String?       // for value: key in monitor.json (btcUsd, usdRub, usdThb, tempC)
    let format: String?       // for value: btc | rate | temp
    let items: [ItemConfig]?  // for scroll and group: the tiles inside
    let wrap: Bool?           // for scroll: false stops at the ends instead of wrapping around (default true)
    let align: String?        // for group: left (default) | center | right
    let onTap: ActionConfig?
    let onLongPress: ActionConfig?
}

struct ProfileConfig: Decodable {
    let id: String
    let name: String
    let native: Bool?
    let systemMode: String?   // for native: standard Touch Bar mode (app | fullControlStrip)
    let items: [ItemConfig]?
}

struct Config: Decodable {
    let defaultProfile: String
    let profiles: [ProfileConfig]
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let support = home.appendingPathComponent("Library/Application Support/touchbar-layers", isDirectory: true)
    static let state = support.appendingPathComponent("state.json")
    static let quotaDir = home.appendingPathComponent("Library/Caches/touchbar-layers", isDirectory: true)
    static let quota = quotaDir.appendingPathComponent("quota.json")
    static var config: URL {
        if let p = ProcessInfo.processInfo.environment["TBL_CONFIG"] { return URL(fileURLWithPath: p) }
        return support.appendingPathComponent("profiles.json")
    }
}

func color(_ s: String?) -> NSColor {
    guard let s else { return .white }
    let c = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard c.count >= 3 else { return .white }
    return NSColor(srgbRed: c[0] / 255, green: c[1] / 255, blue: c[2] / 255, alpha: c.count > 3 ? c[3] : 1)
}

func log(_ s: String) {
    FileHandle.standardError.write("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".data(using: .utf8)!)
}

// Runs actions from the configuration.
enum Actions {
    static func run(_ a: ActionConfig?) {
        guard let a else { return }
        switch a.action {
        case "launchApp":
            guard let app = a.app else { return }
            let url = app.hasPrefix("/") ? URL(fileURLWithPath: app)
                : NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)
            if let url {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
                    if let err { log("launchApp failed: \(err.localizedDescription)") }
                }
            }
        case "openURL":
            if let s = a.url, let u = URL(string: s) { NSWorkspace.shared.open(u) }
        case "refreshQuota":
            // Restart the background collector: it polls right away (and enforces the 5-minute Claude limit itself).
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["kickstart", "-k", "gui/\(getuid())/com.touchbarlayers.quota"]
            try? p.run()
            log("refreshQuota requested")
        case "switchProfile":
            if let id = a.profile { NotificationCenter.default.post(name: .tblSwitchProfile, object: id) }
        default:
            log("unknown action \(a.action)")
        }
    }
}

extension Notification.Name {
    static let tblSwitchProfile = Notification.Name("tbl.switchProfile")
}
