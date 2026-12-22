import CoreLocation
import Foundation

/// Publishes the crew phone's GPS position to `app_config` / `boat_location`.
/// Lives for the whole app, so tracking carries on when Admin is closed or the
/// screen is locked (`location` background mode).
@MainActor
@Observable
final class BoatTracker: NSObject, CLLocationManagerDelegate {
    static let shared = BoatTracker()

    private static let publishInterval: TimeInterval = 20

    /// Crew has pressed Start on this phone and not yet pressed Stop.
    private(set) var isTracking = false
    /// GPS time of the last fix that was successfully saved in this session.
    private(set) var lastPublishedAt: Date?
    private(set) var problem: String?

    private let manager = CLLocationManager()
    private var session = 0
    private var lastAttempt: Date?
    private var isPublishing = false
    private var writeChain: Task<Void, Error>?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        guard !isTracking else { return }
        session += 1
        isTracking = true
        lastPublishedAt = nil
        lastAttempt = nil
        problem = nil
        handleAuthorization()
    }

    /// Stops GPS at once, then saves `isTracking: false`, keeping the last position and its time.
    func stop() async {
        isTracking = false
        session += 1
        problem = nil
        manager.stopUpdatingLocation()
        if Self.canRunInBackground { manager.allowsBackgroundLocationUpdates = false }
        do {
            try await enqueue {
                guard var location = try await SupabaseService.appConfig(BoatLocation.self, key: "boat_location") else { return }
                location.isTracking = false
                try await SupabaseService.saveAppConfig(key: "boat_location", value: location)
            }
        } catch {
            problem = "GPS stopped, but the server could not be told. Check signal, then tap Mark as stopped."
            print("[tracker] stop save failed: \(error)")
        }
    }

    /// Goes through the same queue as GPS writes so neither overwrites the other.
    func setHidden(_ hidden: Bool) async throws {
        try await enqueue { try await SupabaseService.setBoatHidden(hidden) }
    }

    private func enqueue(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = writeChain
        let task = Task { @MainActor in
            _ = await previous?.result
            try await operation()
        }
        writeChain = task
        try await task.value
    }

    private static var canRunInBackground: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("location") == true
    }

    private func handleAuthorization() {
        guard isTracking else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            Task {
                await stop()
                problem = "Location access is off. Allow it in Settings, then start tracking again."
            }
        default:
            // Setting this without the background mode would crash.
            if Self.canRunInBackground {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
            }
            manager.startUpdatingLocation()
        }
    }

    private func receive(_ fix: CLLocation) {
        guard isTracking, !isPublishing else { return }
        // Core Location can hand back an old cached fix first.
        guard abs(fix.timestamp.timeIntervalSinceNow) < 15 else { return }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 200 else {
            if lastPublishedAt == nil {
                problem = "Waiting for an accurate GPS fix. Make sure Precise Location is on."
            }
            return
        }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < Self.publishInterval - 0.5 { return }
        lastAttempt = Date()
        isPublishing = true
        let currentSession = session
        Task {
            defer { isPublishing = false }
            do {
                try await enqueue { [self] in
                    guard session == currentSession else { return }
                    // If this read fails nothing is written, so a hidden boat is never un-hidden.
                    let current = try await SupabaseService.appConfig(BoatLocation.self, key: "boat_location")
                    guard session == currentSession else { return }
                    let location = BoatLocation(
                        latitude: fix.coordinate.latitude,
                        longitude: fix.coordinate.longitude,
                        accuracy: fix.horizontalAccuracy,
                        heading: fix.course >= 0 ? fix.course : nil,
                        speed: fix.speed >= 0 ? fix.speed : nil,
                        updatedAt: ISO8601DateFormatter().string(from: fix.timestamp),
                        isTracking: true,
                        isHidden: current?.isHidden ?? false
                    )
                    try await SupabaseService.saveAppConfig(key: "boat_location", value: location)
                    lastPublishedAt = fix.timestamp
                    problem = nil
                }
            } catch {
                if session == currentSession {
                    problem = "Could not upload the position. Retrying every 20 seconds."
                }
                print("[tracker] publish failed: \(error)")
            }
        }
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let fix = locations.last else { return }
        Task { @MainActor in self.receive(fix) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.handleAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("[tracker] location error: \(error.localizedDescription)")
    }
}
