// Auto-detects the weather location using macOS Location Services.
// Enabled only by "location.auto": true in settings.json (requires user consent:
// macOS asks for permission once). Coordinates are rounded to 0.1° (~11 km)
// and written only locally: ~/Library/Application Support/touchbar-layers/location.json.

import AppKit
import CoreLocation

final class LocationTracker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var timer: Timer?
    static let file = Paths.support.appendingPathComponent("location.json")

    static func enabledInSettings() -> Bool {
        let url = Paths.support.appendingPathComponent("settings.json")
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let loc = o["location"] as? [String: Any] else { return false }
        return loc["auto"] as? Bool ?? false
    }

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 5000
        log("location: status \(manager.authorizationStatus.rawValue)")
        if manager.authorizationStatus == .notDetermined { manager.requestAlwaysAuthorization() }
        manager.startUpdatingLocation()
        // Refresh every 30 minutes in case the system didn't report a change.
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in self?.manager.requestLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last else { return }
        let round1 = { (x: Double) in (x * 10).rounded() / 10 }
        let o: [String: Any] = [
            "lat": round1(l.coordinate.latitude),
            "lon": round1(l.coordinate.longitude),
            "at": ISO8601DateFormatter().string(from: l.timestamp),
            "source": "corelocation",
        ]
        let prev = (try? Data(contentsOf: LocationTracker.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let moved = (prev?["lat"] as? Double) != (o["lat"] as? Double) || (prev?["lon"] as? Double) != (o["lon"] as? Double)
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted]) {
            try? d.write(to: LocationTracker.file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: LocationTracker.file.path)
        }
        if moved {
            log("location changed, refreshing weather")
            Actions.run(ActionConfig(action: "refreshQuota", app: nil, url: nil, profile: nil))
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        log("location error: \(error.localizedDescription)")
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        log("location: authorization \(m.authorizationStatus.rawValue)")
        if m.authorizationStatus == .authorizedAlways { m.startUpdatingLocation() }
    }
}
