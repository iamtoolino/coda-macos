import Foundation

/// The server's dates.
enum ServerDate {
  // Built once: creating ISO formatters per album is slow.
  nonisolated(unsafe) private static let isoWithFraction: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  nonisolated(unsafe) private static let isoPlain: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter
  }()

  /// ISO date-time with or without fractional seconds, else the first 10 characters as a
  /// local date at the start of the day; anything else is no date.
  static func parse(_ value: String?, timeZone: TimeZone = .current) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    if let date = isoWithFraction.date(from: value) ?? isoPlain.date(from: value) { return date }
    guard value.count >= 10 else { return nil }
    let day = DateFormatter()
    day.calendar = Calendar(identifier: .gregorian)
    day.locale = Locale(identifier: "en_US_POSIX")
    day.timeZone = timeZone
    day.dateFormat = "yyyy-MM-dd"
    return day.date(from: String(value.prefix(10)))
  }
}
