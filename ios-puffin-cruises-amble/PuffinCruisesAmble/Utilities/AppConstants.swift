import Foundation

/// The app's own public constants.
///
/// The Supabase URL and publishable key are public by design (protected by the
/// database's row-level security). They are used only when a build arrives
/// without the injected `Config` values, so reads and crew saves never silently
/// fall back to placeholder data.
enum AppConstants {
    static let supabaseURL = "https://hizgugsvbkzjrjsaaxkd.supabase.co"
    static let supabasePublishableKey = "sb_publishable_g6zekmj_iMcihX5nycHKJQ_x8lCRnhW"
    /// The app's live backend (bookings, till sailings, wallet passes).
    static let functionsURL = "https://puffin-cruise-app-wky9lh2-backend.rork.app"
    /// The backend's test copy: identical code, but Stripe runs in TEST mode,
    /// so test cards work and nobody is charged. Used only by Debug builds
    /// (simulator and Run on your device); TestFlight and App Store builds use live.
    static let testFunctionsURL = "https://in0r796f9fdds07w9xb7v-functions.rork.live"
}
