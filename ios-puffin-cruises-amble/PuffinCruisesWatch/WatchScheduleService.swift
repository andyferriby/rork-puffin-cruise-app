import Foundation
import Observation

/// Minimal till-sailings fetch for the watch app — talks to the same backend
/// endpoint the iPhone app uses (`/till/sailings`), so the watch shows exactly
/// what the till sells. The old crew `schedule` config is no longer read.
nonisolated enum WatchScheduleService {
    #if DEBUG
    private static let baseURL = "https://in0r796f9fdds07w9xb7v-functions.rork.live"
    #else
    private static let baseURL = "https://puffin-cruise-app-wky9lh2-backend.rork.app"
    #endif

    /// Open sailings from the till, or nil when the fetch fails (so the UI can
    /// tell "couldn't load" apart from "no sailings").
    static func fetchSailings() async -> [TillSailing]? {
        guard let url = URL(string: "\(baseURL)/till/sailings") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            struct Response: Decodable { let sailings: [TillSailing]? }
            return try JSONDecoder().decode(Response.self, from: data).sailings ?? []
        } catch {
            print("[watch-schedule] till fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Matches a till cruise name to an emoji, like the iPhone app's cruise
    /// matching. Unmatched names get the boat.
    static func emoji(for cruiseName: String) -> String {
        let name = cruiseName.lowercased()
        if name.contains("seal") { return "🦭" }
        if name.contains("puffin") { return "🐧" }
        return "⛵️"
    }
}

@MainActor
@Observable
final class WatchScheduleModel {
    private(set) var todaysSailings: [WatchSailing] = []
    private(set) var nextSailing: WatchSailing?
    private(set) var nextSailingDate: Date?
    private(set) var isLoading = false
    private(set) var loadFailed = false

    private static let ukZone = TimeZone(identifier: "Europe/London") ?? .current

    func load() async {
        isLoading = true
        defer { isLoading = false }

        guard let sailings = await WatchScheduleService.fetchSailings() else {
            loadFailed = true
            return
        }
        loadFailed = false

        let dated = sailings
            .compactMap { sailing in sailing.departureDate.map { (sailing, $0) } }
            .sorted { $0.1 < $1.1 }

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = Self.ukZone
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = Self.ukZone
        timeFormatter.dateFormat = "HH:mm"

        let today = dayFormatter.string(from: Date())
        todaysSailings = dated
            .filter { dayFormatter.string(from: $0.1) == today }
            .map { sailing, date in
                WatchSailing(
                    time: timeFormatter.string(from: date),
                    cruiseName: sailing.cruiseName,
                    cruiseEmoji: WatchScheduleService.emoji(for: sailing.cruiseName),
                    date: date
                )
            }

        // The next departure across all days the till has open, not just today's.
        if let upcoming = dated.first(where: { $0.1 > Date() }) {
            nextSailing = WatchSailing(
                time: timeFormatter.string(from: upcoming.1),
                cruiseName: upcoming.0.cruiseName,
                cruiseEmoji: WatchScheduleService.emoji(for: upcoming.0.cruiseName),
                date: upcoming.1
            )
            nextSailingDate = upcoming.1
        } else {
            nextSailing = nil
            nextSailingDate = nil
        }
    }
}
