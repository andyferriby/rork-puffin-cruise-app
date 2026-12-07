import Foundation

/// An open sailing from the till (QuayPOS), as returned by the backend's
/// `/till/sailings` bridge proxy — same shape the iPhone app decodes.
nonisolated struct TillSailing: Decodable, Hashable {
    let id: String
    let cruiseName: String
    let departureAt: String
    let capacity: Int
    let notes: String?
    let remaining: Int

    // The till bridge returns snake_case keys.
    enum CodingKeys: String, CodingKey {
        case id
        case cruiseName = "cruise_name"
        case departureAt = "departure_at"
        case capacity
        case notes
        case remaining
    }

    var departureDate: Date? {
        TillSailing.iso8601.date(from: departureAt)
    }

    static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

nonisolated struct WatchSailing: Identifiable, Hashable {
    let time: String
    let cruiseName: String
    let cruiseEmoji: String
    let date: Date

    var id: String { "\(time)-\(cruiseName)" }
}
