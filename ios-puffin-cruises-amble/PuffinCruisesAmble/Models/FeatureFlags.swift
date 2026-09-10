import Foundation

/// Crew-controlled launch switches stored in the shared Supabase `app_config`
/// under the key `feature_flags`. Both features start hidden until the crew
/// turns them on from the admin panel — nothing is hardcoded in the app.
nonisolated struct FeatureFlags: Codable, Equatable {
    var bookingEnabled: Bool
    var membershipEnabled: Bool

    /// Missing config or a failed fetch keeps both hidden (pre-launch state).
    static let `default` = FeatureFlags(bookingEnabled: false, membershipEnabled: false)
}
