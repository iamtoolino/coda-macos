import Foundation

/// A headed run of a browser's list: a letter, a month, a year or a rating (REQ-LIB-5).
struct BrowserSection<Item: Identifiable & Equatable & Sendable>: Identifiable, Equatable, Sendable {
  /// Its place in the list: a title can come back later.
  let id: Int
  let title: String
  let items: [Item]
}

/// A heading, or as many items as stand side by side.
struct BrowserLine<Item: Identifiable & Equatable & Sendable>: Identifiable where Item.ID == String {
  let id: String
  var title: String?
  var items: [Item] = []
}

/// The headings of Artists and Albums. Letter rules follow Coda Android's `LibraryIndex.kt`.
enum BrowserFacts {
  static func lines<Item>(_ sections: [BrowserSection<Item>], columns: Int) -> [BrowserLine<Item>] {
    sections.flatMap { section in
      [BrowserLine(id: "section-\(section.id)", title: section.title)]
        + stride(from: 0, to: section.items.count, by: columns).map { start in
          let items = Array(section.items[start..<min(start + columns, section.items.count)])
          return BrowserLine(id: "line-\(items[0].id)", items: items)
        }
    }
  }

  // MARK: Artists

  /// All artists by name under their letters, "#" last.
  static func artistSections(_ artists: [RemoteArtist]) -> [BrowserSection<RemoteArtist>] {
    let keyed = artists.map { artist in
      let key = stripArticle(artist.name)
      return (artist: artist, key: key, letter: letter(key))
    }
    let sorted = keyed.sorted { one, other in
      if one.letter != other.letter { return one.letter != "#" && (other.letter == "#" || one.letter < other.letter) }
      return one.key.localizedStandardCompare(other.key) == .orderedAscending
    }
    return group(sorted.map { ($0.artist, $0.letter) })
  }

  /// The artists whose name contains `filter`, without regard to case or accents.
  static func filtered(_ sections: [BrowserSection<RemoteArtist>], by filter: String) -> [BrowserSection<RemoteArtist>] {
    let needle = fold(filter)
    guard !needle.isEmpty else { return sections }
    return sections.compactMap { section in
      let items = section.items.filter { fold($0.name).contains(needle) }
      return items.isEmpty ? nil : BrowserSection(id: section.id, title: section.title, items: items)
    }
  }

  /// The first artist whose name starts with the letters typed, with or without its article.
  static func typed(_ prefix: String, in sections: [BrowserSection<RemoteArtist>]) -> RemoteArtist? {
    let needle = fold(prefix)
    guard !needle.isEmpty else { return nil }
    return sections.lazy.flatMap(\.items).first {
      fold(stripArticle($0.name)).hasPrefix(needle) || fold($0.name).hasPrefix(needle)
    }
  }

  /// The artists of `albums`, each once, without compilations.
  static func recentArtists(of albums: [RemoteAlbum], in artists: [RemoteArtist], limit: Int = 24) -> [RemoteArtist] {
    // Distinct artists can share a name (or differ only by case); keep the first match.
    let byID = Dictionary(artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let byName = Dictionary(artists.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    var seen: Set<String> = []
    var result: [RemoteArtist] = []
    for album in albums where result.count < limit {
      let artist = album.artistId.flatMap { byID[$0] } ?? byName[album.artistName.lowercased()]
      if let artist, !artist.isVariousArtists, seen.insert(artist.id).inserted { result.append(artist) }
    }
    return result
  }

  // MARK: Albums

  /// The server's order, under the dates, years, ratings or letters it is sorted by.
  static func albumSections(
    _ albums: [RemoteAlbum], kind: AlbumCollectionKind, now: Date = .now, calendar: Calendar = .current
  ) -> [BrowserSection<RemoteAlbum>] {
    group(
      albums.map { album in
        let title =
          switch kind {
          case .recentlyAdded: date(album.created, now: now, calendar: calendar)
          case .recentlyPlayed: date(album.played, now: now, calendar: calendar, namesDays: true)
          // The year the server sorts by, else the one Coda shows.
          case .recentReleases: (album.year ?? album.releaseYear).flatMap { $0 > 0 ? String($0) : nil } ?? "Undated"
          case .topRated: stars(album.userRating ?? 0)
          case .favourites: ""
          case .alphabetical: letter(titleKey(album))
          }
        return (album, title)
      })
  }

  static func stars(_ rating: Int) -> String { String(repeating: "★", count: max(0, rating)) }

  /// "This week" (from Monday), "Earlier in November", the months before it in this year, then years, as Coda Android
  /// has them. With `namesDays`, "Today" and "Yesterday" come first.
  private static func date(_ value: String?, now: Date, calendar: Calendar, namesDays: Bool = false) -> String {
    guard let date = ServerDate.parse(value, timeZone: calendar.timeZone) else { return "Unknown date" }
    var weeks = Calendar(identifier: .iso8601)
    weeks.timeZone = calendar.timeZone
    let today = weeks.startOfDay(for: now)
    if namesDays {
      if date >= today { return "Today" }
      if let yesterday = weeks.date(byAdding: .day, value: -1, to: today), date >= yesterday { return "Yesterday" }
    }
    if let week = weeks.dateInterval(of: .weekOfYear, for: now), date >= week.start { return "This week" }
    let parts = weeks.dateComponents([.year, .month], from: date)
    let current = weeks.dateComponents([.year, .month], from: now)
    guard let year = parts.year, let month = parts.month, year == current.year else { return String(parts.year ?? 0) }
    return month == current.month ? "Earlier in \(englishMonths[month - 1])" : englishMonths[month - 1]
  }

  private static let englishMonths: [String] = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = AlbumFacts.english
    return calendar.standaloneMonthSymbols
  }()

  /// Runs of neighbours with the same title.
  private static func group<Item>(_ items: [(Item, String)]) -> [BrowserSection<Item>] {
    var sections: [BrowserSection<Item>] = []
    var run: [Item] = []
    for (index, (item, title)) in items.enumerated() {
      run.append(item)
      if index + 1 == items.count || items[index + 1].1 != title {
        sections.append(BrowserSection(id: sections.count, title: title, items: run))
        run = []
      }
    }
    return sections
  }

  // MARK: Letters

  /// Navidrome's default ignored articles, as Coda Android has them; album lists carry no server list.
  private static let ignoredArticles = ["The", "El", "La", "Los", "Las", "Le", "Les", "Os", "As", "O", "A"]

  /// The server's `sortName` when present, else the title without a leading ignored article.
  static func titleKey(_ album: RemoteAlbum) -> String {
    album.sortName?.trimmingCharacters(in: .whitespaces).nonEmpty ?? stripArticle(album.name)
  }

  static func stripArticle(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespaces)
    for article in ignoredArticles where trimmed.count > article.count + 1 {
      if let range = trimmed.range(of: article + " ", options: [.caseInsensitive, .anchored]) {
        return String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespaces)
      }
    }
    return trimmed
  }

  private static let specialFolds: [Character: String] = [
    "ø": "o", "æ": "ae", "œ": "oe", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ß": "ss", "ı": "i",
  ]

  /// Trim, lowercase, drop accents, then map the letters that do not decompose.
  static func fold(_ key: String) -> String {
    key.trimmingCharacters(in: .whitespaces)
      .lowercased()
      .folding(options: .diacriticInsensitive, locale: nil)
      .reduce(into: "") { result, character in result += specialFolds[character] ?? String(character) }
  }

  /// "A"…"Z" for a Latin first letter, otherwise "#".
  static func letter(_ key: String) -> String {
    guard let first = fold(String(key.prefix(1))).unicodeScalars.first, ("a"..."z").contains(first) else { return "#" }
    return String(first).uppercased()
  }
}

/// Letters typed within a second of each other make one name; a space counts inside one (BP-UI-11).
struct TypeSelect {
  private(set) var text = ""
  private var last = Date.distantPast

  /// False when `characters` belong to no name.
  mutating func type(_ characters: String, at now: Date) -> Bool {
    let goesOn = !text.isEmpty && now.timeIntervalSince(last) < 1
    guard !characters.isEmpty,
      characters.unicodeScalars.allSatisfy({
        CharacterSet.alphanumerics.contains($0)
          || (goesOn && CharacterSet.whitespaces.union(.punctuationCharacters).contains($0))
      })
    else { return false }
    text = goesOn ? text + characters : characters
    last = now
    return true
  }
}
