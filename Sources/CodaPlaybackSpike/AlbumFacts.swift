import Foundation

/// What kind of release an album is, from its release types (OpenSubsonic). Without types it is an album, or a
/// compilation when the server says so.
enum ReleaseKind: Equatable {
  case album
  case ep
  case single
  case live
  case compilation

  init(_ album: RemoteAlbum) {
    let types = Set((album.releaseTypes ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    if types.contains("live") {
      self = .live
    } else if types.contains("compilation") || album.isCompilation == true {
      self = .compilation
    } else if types.contains("ep") {
      self = .ep
    } else if types.contains("single") {
      self = .single
    } else {
      self = .album
    }
  }

  /// The word that starts the album page's line; a plain album has none.
  var label: String? {
    switch self {
    case .album: nil
    case .ep: "EP"
    case .single: "Single"
    case .live: "Live"
    case .compilation: "Compilation"
    }
  }
}

/// The words of the album page. What the server doesn't know is left out.
enum AlbumFacts {
  struct Fact: Hashable {
    let label: String
    let value: String
  }

  /// "2021 · Deluxe Edition · 12 songs · 1h 11m", an EP, single, live album or compilation named first. `spoken`: the
  /// length in words, for VoiceOver.
  static func headerLine(_ album: RemoteAlbum, spoken: Bool = false) -> String {
    let seconds = album.duration ?? 0
    return [
      ReleaseKind(album).label,
      album.releaseYear.map(String.init),
      album.version?.nonEmpty,
      album.songCount.map { countLabel($0, "song") },
      spoken ? spokenCollectionDuration(seconds) : formatCollectionDuration(seconds),
    ].compactMap { $0?.nonEmpty }.joined(separator: " · ")
  }

  static func artistAndYear(_ album: RemoteAlbum) -> String {
    [album.artistName.nonEmpty, album.releaseYear.map(String.init)].compactMap { $0 }.joined(separator: " · ")
  }

  static func facts(_ page: AlbumPage, now: Date = .now, calendar: Calendar = .current) -> [Fact] {
    let album = page.album
    let played = ServerDate.parse(album.played).map { lastPlayed($0, now: now, calendar: calendar) }
    let added = ServerDate.parse(album.created).map { monthAndYear($0, style: "MMM yyyy", calendar: calendar) }
    let labels = (album.recordLabels ?? []).compactMap { $0.name?.nonEmpty }.joined(separator: ", ")
    return [("Last Played", played), ("Added", added), ("Label", labels.nonEmpty), ("Format", format(page.songs))]
      .compactMap { label, value in value.map { Fact(label: label, value: $0) } }
  }

  static func lastPlayed(_ date: Date, now: Date, calendar: Calendar) -> String {
    sentenceCased(relative(date, now: now, calendar: calendar))
  }

  /// "FLAC 16/44.1", or only "MP3" for a lossy or unclear one; nil when the songs differ.
  static func format(_ songs: [RemoteSong]) -> String? {
    let formats = Set(songs.map(format))
    return formats.count == 1 ? formats.first ?? nil : nil
  }

  /// Only these always hold lossless sound. "m4a" can be either.
  private static let losslessSuffixes: Set = ["flac", "alac", "wav", "aif", "aiff", "ape", "wv"]

  private static func format(_ song: RemoteSong) -> String? {
    guard let suffix = song.suffix?.nonEmpty else { return nil }
    let name = suffix.uppercased()
    guard losslessSuffixes.contains(suffix.lowercased()), let depth = song.bitDepth, depth > 0,
      let rate = song.samplingRate, rate > 0
    else { return name }
    return "\(name) \(depth)/\((Double(rate) / 1_000).formatted(.number.grouping(.never).locale(english)))"
  }

  /// "today", "yesterday", "3 days ago", "2 weeks ago", then "in March", with the year when it is another one.
  static func relative(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: min(date, now)), to: calendar.startOfDay(for: now)).day ?? 0
    switch days {
    case ..<1: return "today"
    case 1: return "yesterday"
    case 2..<7: return "\(days) days ago"
    case 7..<14: return "a week ago"
    case 14..<30: return "\(days / 7) weeks ago"
    default:
      let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
      return "in " + monthAndYear(date, style: isThisYear ? "MMMM" : "MMMM yyyy", calendar: calendar)
    }
  }

  /// Coda's words are English, so its months are too.
  static let english = Locale(identifier: "en_US_POSIX")

  private static func monthAndYear(_ date: Date, style: String, calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = english
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = style
    return formatter.string(from: date)
  }

  static func sentenceCased(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
  }
}

/// Where the user left an album: the song its bookmark names (BP-AR-1), as a place in the loaded album.
struct AlbumResumePoint: Equatable, Sendable {
  let index: Int
  let songID: String
  let changed: Date?
  /// The share of the album before the song.
  let progress: Double

  /// Nil when the album no longer has the song.
  init?(_ item: AlbumResumeItem, in page: AlbumPage) {
    guard let index = page.songs.firstIndex(where: { $0.id == item.resumeSongID }) else { return nil }
    self.index = index
    songID = item.resumeSongID
    changed = ServerDate.parse(item.changed)
    progress = Double(index) / Double(page.songs.count)
  }
}

/// What the album page's button does.
enum AlbumPrimaryAction: Equatable {
  case play
  case resume(AlbumResumePoint)
  /// The current song is of this album, and paused.
  case continueQueue
  case pause

  /// The album of the current song shows no resume point (BP-AR-1).
  init(isCurrent: Bool, isPlaying: Bool, resumePoint: AlbumResumePoint?) {
    if isCurrent {
      self = isPlaying ? .pause : .continueQueue
    } else {
      self = resumePoint.map(Self.resume) ?? .play
    }
  }

  var title: String {
    switch self {
    case .play: "Play"
    case .resume(let point): "Resume Song \(point.index + 1)"
    case .continueQueue: "Resume"
    case .pause: "Pause"
    }
  }

  var symbol: String { self == .pause ? "pause.fill" : "play.fill" }
}
