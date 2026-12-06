import Observation
import SwiftUI

/// Shared schedule + config state.
///
/// Sailing times come from the till (QuayPOS) via the backend, so customers see
/// exactly what the till sells. The crew `schedule` config in Supabase still
/// supplies cruise descriptions, prices, the notice and the contact phone.
@Observable
final class ScheduleStore {
    var config: ScheduleConfig = .fallback
    var tillSailings: [TillSailing] = []
    var sailingsError: String?
    var isLoading = false
    var hasLoaded = false

    var cruises: [Cruise] { config.cruises }

    /// Till sailings grouped by UK calendar day, earliest first.
    var days: [DaySchedule] { Self.days(from: tillSailings, cruises: config.cruises) }

    /// The first day with sailings (today when the till has sailings today).
    var today: DaySchedule? { days.first }

    /// True when `today` really is today's date in the UK.
    var firstDayIsToday: Bool {
        guard let first = days.first else { return false }
        return first.date == Self.dayFormatter.string(from: Date())
    }

    func cruise(id: String) -> Cruise? {
        config.cruises.first { $0.id == id }
    }

    func load(force: Bool = false) async {
        if hasLoaded && !force { return }
        isLoading = true
        async let nextConfig = SupabaseService.fetchSchedule()
        async let nextSailings = Self.loadTillSailings()
        config = await nextConfig
        switch await nextSailings {
        case let .success(sailings):
            tillSailings = sailings
            sailingsError = nil
        case let .failure(error):
            // Keep the last good till sailings; never show made-up times.
            sailingsError = error.localizedDescription
            if !hasLoaded { tillSailings = [] }
        }
        isLoading = false
        hasLoaded = true
    }

    private static func loadTillSailings() async -> Result<[TillSailing], Error> {
        do {
            return .success(try await BookingAPI.fetchTillSailings())
        } catch {
            print("[sailings] till fetch failed: \(error.localizedDescription)")
            return .failure(error)
        }
    }

    // MARK: - Till → day schedule

    private static let ukZone = TimeZone(identifier: "Europe/London") ?? .current

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ukZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ukZone
        f.dateFormat = "HH:mm"
        return f
    }()

    static func days(from sailings: [TillSailing], cruises: [Cruise]) -> [DaySchedule] {
        let dated = sailings
            .compactMap { sailing in sailing.departureDate.map { (sailing, $0) } }
            .sorted { $0.1 < $1.1 }
        var order: [String] = []
        var byDay: [String: [SailingTime]] = [:]
        for (sailing, date) in dated {
            let day = dayFormatter.string(from: date)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(
                SailingTime(
                    time: timeFormatter.string(from: date),
                    cruiseId: cruiseId(for: sailing.cruiseName, cruises: cruises),
                    note: note(for: sailing)
                )
            )
        }
        return order.map { DaySchedule(date: $0, weather: nil, times: byDay[$0] ?? []) }
    }

    /// Matches a till cruise name to a crew cruise (for emoji, duration and
    /// prices). Unmatched names are shown as the till names them.
    private static func cruiseId(for tillName: String, cruises: [Cruise]) -> String {
        let name = tillName.lowercased()
        if let exact = cruises.first(where: { $0.name.lowercased() == name }) { return exact.id }
        if name.contains("seal"), let seal = cruises.first(where: { $0.id == "seal" }) { return seal.id }
        if name.contains("puffin"), let puffin = cruises.first(where: { $0.id == "puffin-1h" }) { return puffin.id }
        return tillName
    }

    private static func note(for sailing: TillSailing) -> String? {
        var parts: [String] = []
        if sailing.remaining <= 0 {
            parts.append("Full")
        } else if sailing.remaining <= 10 {
            parts.append("\(sailing.remaining) space\(sailing.remaining == 1 ? "" : "s") left")
        }
        if let notes = sailing.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            parts.append(notes)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Tracks whether onboarding has been shown, matching `@puffin_has_seen_onboarding`.
@Observable
final class AppSettings {
    private let onboardingKey = "puffin_has_seen_onboarding"

    var hasSeenOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasSeenOnboarding, forKey: onboardingKey) }
    }

    var showAdmin = false
    var featureFlags: FeatureFlags = .default

    var isBookingEnabled: Bool { featureFlags.bookingEnabled }
    var isMembershipEnabled: Bool { featureFlags.membershipEnabled }

    /// Pulls the crew's launch switches so the UI can show or hide Book and
    /// Member without an app update.
    func loadFlags() async {
        featureFlags = await SupabaseService.fetchFeatureFlags()
    }

    init() {
        hasSeenOnboarding = UserDefaults.standard.bool(forKey: onboardingKey)
    }
}
