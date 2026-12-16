import Foundation

/// The server's dates.
enum ServerDate {
  // Values, not `ISO8601DateFormatter`: Albums reads its dates away from the main actor while views read theirs.
  private static let isoWithFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  private static let isoPlain = Date.ISO8601FormatStyle()

  /// ISO date-time with or without fractional seconds, else the first 10 characters as a
  /// local date at the start of the day; anything else is no date.
  static func parse(_ value: String?, timeZone: TimeZone = .current) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    if let date = (try? isoWithFraction.parse(value)) ?? (try? isoPlain.parse(value)) { return date }
    guard value.count >= 10 else { return nil }
    let day = DateFormatter()
    day.calendar = Calendar(identifier: .gregorian)
    day.locale = Locale(identifier: "en_US_POSIX")
    day.timeZone = timeZone
    day.dateFormat = "yyyy-MM-dd"
    return day.date(from: String(value.prefix(10)))
  }
}
