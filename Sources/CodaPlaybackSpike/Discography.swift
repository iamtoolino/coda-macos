import Foundation

/// An artist's albums as the artist page lists them (REQ-LIB-2). Pure, so tests need no server.
struct Discography: Equatable {
  struct Section: Equatable, Identifiable {
    enum Kind: Int, CaseIterable {
      case albums, epsAndSingles, live, compilations, appearsOn

      var title: String {
        switch self {
        case .albums: "Albums"
        case .epsAndSingles: "EPs & Singles"
        case .live: "Live"
        case .compilations: "Compilations"
        case .appearsOn: "Appears On"
        }
      }
    }

    let kind: Kind
    let albums: [RemoteAlbum]
    var id: Kind { kind }
  }

  /// The order every artist page uses.
  static let newestFirstKey = "artist-page-newest-first"
  static var savedOrderIsNewestFirst: Bool { UserDefaults.standard.bool(forKey: newestFirstKey) }

  let sections: [Section]

  /// `appearances`: albums of others with a song by the artist.
  init(_ page: ArtistPage, appearances: [RemoteAlbum] = [], newestFirst: Bool = false) {
    // The server may list albums the artist only plays on beside their own.
    let isOwn = { (album: RemoteAlbum) in page.artist.isVariousArtists || album.isRelease(of: page.artist) }
    let others = page.albums.filter { !isOwn($0) }
    let grouped = Dictionary(grouping: page.albums.filter(isOwn)) {
      page.artist.isVariousArtists ? .compilations : Section.Kind($0)
    }
    let listed = Set(page.albums.map(\.id))
    let appearsOn = others + appearances.filter { !listed.contains($0.id) }
    sections = Section.Kind.allCases.compactMap { kind in
      let albums = kind == .appearsOn ? appearsOn : grouped[kind] ?? []
      return albums.isEmpty ? nil : Section(kind: kind, albums: albums.byReleaseDate(newestFirst: newestFirst))
    }
  }

  /// The artist's own albums in the page's order.
  var own: [RemoteAlbum] { sections.filter { $0.kind != .appearsOn }.flatMap(\.albums) }
}

extension Discography.Section.Kind {
  fileprivate init(_ album: RemoteAlbum) {
    self = switch ReleaseKind(album) {
    case .album: .albums
    case .ep, .single: .epsAndSingles
    case .live: .live
    case .compilation: .compilations
    }
  }
}

extension RemoteAlbum {
  /// By the artist's id where the server names one, else by name.
  func isRelease(of artist: RemoteArtist) -> Bool {
    if let artists, !artists.isEmpty { return artists.contains { $0.id == artist.id } }
    if let artistId, !artistId.isEmpty { return artistId == artist.id }
    if !artistName.isEmpty { return artistName.caseInsensitiveCompare(artist.name) == .orderedSame }
    return true
  }
}

extension RemoteSong {
  /// By the artist's id where the server names one, else by name.
  func isBy(_ artist: RemoteArtist) -> Bool {
    let ids = (artists ?? []).map(\.id) + [artistId].compactMap { $0?.nonEmpty }
    return ids.isEmpty ? artistName.caseInsensitiveCompare(artist.name) == .orderedSame : ids.contains(artist.id)
  }
}

extension [RemoteAlbum] {
  /// Albums without a year come last in either direction.
  func byReleaseDate(newestFirst: Bool = false) -> [RemoteAlbum] {
    let dated = filter { $0.releaseYear != nil }.sorted {
      if $0.chronologicalReleaseKey != $1.chronologicalReleaseKey {
        return $0.chronologicalReleaseKey < $1.chronologicalReleaseKey
      }
      return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }
    let undated = filter { $0.releaseYear == nil }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    return (newestFirst ? dated.reversed() : dated) + undated
  }
}

/// The words beneath an artist's photo, worked out from the artist's own albums.
enum ArtistFacts {
  static func genres(_ albums: [RemoteAlbum], limit: Int = 6) -> [String] {
    var counts: [String: (name: String, count: Int)] = [:]
    for genre in albums.flatMap(\.genreNames) {
      counts[genre.lowercased(), default: (genre, 0)].count += 1
    }
    return counts.values
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
      .prefix(limit)
      .map(\.name)
  }

  /// The rated albums, best first; those rated the same keep their order.
  static func bestRated(_ albums: [RemoteAlbum], rating: (RemoteAlbum) -> Int?) -> [RemoteAlbum] {
    Dictionary(grouping: albums.filter { rating($0) != nil }) { rating($0) ?? 0 }
      .sorted { $0.key > $1.key }
      .flatMap(\.value)
  }

  static func facts(
    _ albums: [RemoteAlbum], rating: (RemoteAlbum) -> Int?, now: Date = .now, calendar: Calendar = .current
  ) -> [AlbumFacts.Fact] {
    let songs = albums.compactMap(\.songCount).reduce(0, +)
    let ratings = albums.compactMap(rating)
    let mean = Double(ratings.reduce(0, +)) / Double(max(ratings.count, 1))
    return [
      ("Songs", songs > 0 ? songs.formatted() : nil),
      (
        "Last Played",
        albums.compactMap { LibraryRangeLabel.parseDate($0.played) }.max()
          .map { AlbumFacts.lastPlayed($0, now: now, calendar: calendar) }
      ),
      ("Rating", ratings.isEmpty ? nil : "★ " + mean.formatted(.number.precision(.fractionLength(1)).locale(AlbumFacts.english))),
    ].compactMap { label, value in value.map { AlbumFacts.Fact(label: label, value: $0) } }
  }
}

/// The words of the playlist page.
enum PlaylistFacts {
  /// "11 songs · 48m". `spoken`: the length in words, for VoiceOver.
  static func sizeLine(_ playlist: RemotePlaylist, spoken: Bool = false) -> String {
    let seconds = playlist.duration ?? playlist.songs.compactMap(\.duration).reduce(0, +)
    return [
      countLabel(playlist.songCount ?? playlist.songs.count, "song"),
      spoken ? spokenCollectionDuration(seconds) : formatCollectionDuration(seconds),
    ].compactMap(\.nonEmpty).joined(separator: " · ")
  }

  /// "11 songs · 48m · from 5 albums".
  static func headerLine(_ playlist: RemotePlaylist, spoken: Bool = false) -> String {
    let albums = Set(playlist.songs.compactMap(\.albumId?.nonEmpty)).count
    return sizeLine(playlist, spoken: spoken) + (albums > 1 ? " · from \(albums) albums" : "")
  }

  /// "Made by Anna · updated a week ago".
  static func madeBy(_ playlist: RemotePlaylist, now: Date = .now, calendar: Calendar = .current) -> String? {
    let updated = LibraryRangeLabel.parseDate(playlist.changed)
      .map { "updated " + AlbumFacts.relative($0, now: now, calendar: calendar) }
    let owner = playlist.owner?.nonEmpty.map { "Made by \($0)" }
    return [owner, owner == nil ? updated.map(AlbumFacts.sentenceCased) : updated]
      .compactMap { $0 }.joined(separator: " · ").nonEmpty
  }
}
