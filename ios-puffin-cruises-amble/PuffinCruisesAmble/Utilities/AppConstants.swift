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
    /// The app's backend (bookings, till sailings, wallet passes).
    static let functionsURL = "https://puffin-cruise-app-wky9lh2-backend.rork.app"
}
