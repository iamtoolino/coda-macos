import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let codaQueueDropItem = UTType(
    exportedAs: "io.github.iamtoolino.coda.macos.queue-drop-item",
    conformingTo: .data
  )
}

struct LibraryQueueDragItem: Codable, Hashable, Sendable {
  enum Kind: String, Codable, Sendable {
    case album
    case albumDisc
    case artist
    case playlist
    case song
    case songs
  }

  let kind: Kind
  let id: String
  var discNumber: Int? = nil
  var songIDs: [String]? = nil
  var canonicalAlbumArtworkID: String? = nil
  /// The song's place in the list it was dragged from.
  var listIndex: Int? = nil

  static func album(_ id: String) -> Self { Self(kind: .album, id: id) }
  static func albumDisc(_ id: String, discNumber: Int) -> Self {
    Self(
      kind: .albumDisc,
      id: id,
      discNumber: max(1, discNumber)
    )
  }
  static func artist(_ id: String) -> Self { Self(kind: .artist, id: id) }
  static func playlist(_ id: String) -> Self { Self(kind: .playlist, id: id) }
  static func song(_ id: String, canonicalAlbumArtworkID: String? = nil, listIndex: Int? = nil) -> Self {
    Self(kind: .song, id: id, canonicalAlbumArtworkID: canonicalAlbumArtworkID, listIndex: listIndex)
  }
  static func songs(
    _ ids: [String], canonicalAlbumArtworkID: String? = nil
  ) -> Self {
    Self(
      kind: .songs,
      id: ids.first ?? "",
      songIDs: ids,
      canonicalAlbumArtworkID: canonicalAlbumArtworkID
    )
  }
}

/// What a drop from the library adds. A system list hands over a dragged selection row by row, the grabbed one first:
/// its songs go back into the list's order, and into one item so they are read together.
func libraryDropItems(_ items: [QueueDropItem]) -> [LibraryQueueDragItem] {
  let library = items.compactMap { item in
    if case .library(let item) = item { item } else { nil }
  }
  let rows = library.filter { $0.kind == .song && $0.listIndex != nil }
  guard let first = rows.first, rows.count == library.count, library.count > 1 else { return library }
  let ordered = rows.sorted { ($0.listIndex ?? 0) < ($1.listIndex ?? 0) }
  guard rows.allSatisfy({ $0.canonicalAlbumArtworkID == first.canonicalAlbumArtworkID }) else { return ordered }
  return [.songs(ordered.map(\.id), canonicalAlbumArtworkID: first.canonicalAlbumArtworkID)]
}

enum QueueDropItem: Codable, Hashable, Sendable, Transferable {
  case library(LibraryQueueDragItem)
  /// The queue's own songs.
  case reorder([UUID])

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .codaQueueDropItem)
  }
}

extension DragConfiguration {
  static func codaInternal(allowMove: Bool = false) -> Self {
    Self(
      operationsWithinApp: .init(allowCopy: true, allowMove: allowMove),
      operationsOutsideApp: .init(allowCopy: false)
    )
  }
}

func reorderedQueueIDs(
  _ currentIDs: [UUID],
  moving movingIDs: [UUID],
  before targetID: UUID?
) -> [UUID]? {
  let movingSet = Set(movingIDs)
  guard !movingSet.isEmpty,
    movingSet.count == movingIDs.count,
    movingSet.isSubset(of: Set(currentIDs)),
    targetID.map({ !movingSet.contains($0) }) ?? true
  else { return nil }

  let orderedMovingIDs = currentIDs.filter { movingSet.contains($0) }
  var reordered = currentIDs.filter { !movingSet.contains($0) }
  let insertionIndex: Int
  if let targetID {
    guard let targetIndex = reordered.firstIndex(of: targetID) else { return nil }
    insertionIndex = targetIndex
  } else {
    insertionIndex = reordered.endIndex
  }
  reordered.insert(contentsOf: orderedMovingIDs, at: insertionIndex)
  return reordered == currentIDs ? nil : reordered
}

struct ServerDetails: Equatable, Sendable {
  let software: String?
  let version: String?
  let apiVersion: String?
  let supportsOpenSubsonic: Bool?
}

struct QueueEntry: Identifiable, Hashable, Sendable {
  let id: UUID
  let sourceID: String
  let url: URL
  let cover: CoverReference?
  let title: String
  let artist: String
  let album: String
  let albumID: String?
  let trackNumber: Int?
  let discNumber: Int?
  let discSubtitle: String?
  let durationSeconds: Int
  let formatDescription: String
  let albumArtist: String?
  let artists: [RemoteArtistReference]
  let albumArtists: [RemoteArtistReference]
  let isCompilation: Bool?
  let replayGain: ReplayGainMetadata?
  // Narrow intent hint for Resume actions whose remaining queue may contain just one song.
  var albumContinuationID: String? = nil

  var albumArtistName: String { albumArtist?.nonEmpty ?? artist }
  var artistCredit: ArtistCredit { ArtistCredit(name: artist, artists: artists) }

  init(
    id: UUID = UUID(),
    sourceID: String,
    url: URL,
    cover: CoverReference? = nil,
    title: String,
    artist: String = "",
    album: String = "",
    albumID: String? = nil,
    trackNumber: Int? = nil,
    discNumber: Int? = nil,
    discSubtitle: String? = nil,
    durationSeconds: Int = 0,
    formatDescription: String = "",
    albumArtist: String? = nil,
    artists: [RemoteArtistReference] = [],
    albumArtists: [RemoteArtistReference] = [],
    isCompilation: Bool? = nil,
    replayGain: ReplayGainMetadata? = nil
  ) {
    self.id = id
    self.sourceID = sourceID
    self.url = url
    self.cover = cover
    self.title = title
    self.artist = artist
    self.album = album
    self.albumID = albumID
    self.trackNumber = trackNumber
    self.discNumber = discNumber
    self.discSubtitle = discSubtitle
    self.durationSeconds = durationSeconds
    self.formatDescription = formatDescription
    self.albumArtist = albumArtist
    self.artists = artists
    self.albumArtists = albumArtists
    self.isCompilation = isCompilation
    self.replayGain = replayGain
  }
}

struct RemoteSong: Decodable, Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  var album: String? = nil
  var artist: String? = nil
  var displayArtist: String? = nil
  var artists: [RemoteArtistReference]? = nil
  var displayAlbumArtist: String? = nil
  var albumArtists: [RemoteArtistReference]? = nil
  var isCompilation: Bool? = nil
  var albumId: String? = nil
  var artistId: String? = nil
  var coverArt: String? = nil
  var track: Int? = nil
  var discNumber: Int? = nil
  var discSubtitle: String? = nil
  var duration: Int? = nil
  var year: Int? = nil
  var suffix: String? = nil
  var contentType: String? = nil
  var type: String? = nil
  var mediaType: String? = nil
  var bitRate: Int? = nil
  var bitDepth: Int? = nil
  var samplingRate: Int? = nil
  @LossyReplayGain var replayGain: ReplayGainMetadata? = nil

  var albumName: String { album ?? "" }
  var artistName: String { displayArtist?.nonEmpty ?? artist ?? "" }
  var albumArtistName: String { displayAlbumArtist?.nonEmpty ?? artistName }
  var artistCredit: ArtistCredit {
    ArtistCredit(name: artistName, artists: artists ?? [], legacyArtistID: artistId)
  }

  func applyingAlbum(_ album: RemoteAlbum) -> RemoteSong {
    var song = self
    song.displayAlbumArtist = album.artistName.nonEmpty ?? displayAlbumArtist
    song.albumArtists = album.artists ?? albumArtists
    song.isCompilation = album.isCompilation ?? isCompilation
    return song
  }
  var albumArtworkID: String? {
    if let albumId, !albumId.isEmpty { return albumId }
    return coverArt
  }

  var technicalSummary: String {
    var parts: [String] = []
    if let suffix, !suffix.isEmpty {
      parts.append(suffix.uppercased())
    }
    if let bitDepth {
      parts.append("\(bitDepth)-bit")
    }
    if let samplingRate {
      let kilohertz = Double(samplingRate) / 1_000
      parts.append(kilohertz.formatted(.number.precision(.fractionLength(0...1))) + " kHz")
    }
    if let bitRate {
      parts.append("\(bitRate) kbps")
    }
    return parts.joined(separator: " · ")
  }
}

struct RemoteAlbum: Decodable, Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  var artist: String? = nil
  var displayArtist: String? = nil
  var artists: [RemoteArtistReference]? = nil
  var isCompilation: Bool? = nil
  var artistId: String? = nil
  var coverArt: String? = nil
  var songCount: Int? = nil
  var duration: Int? = nil
  var created: String? = nil
  var year: Int? = nil
  var originalReleaseDate: ItemDate? = nil
  var releaseDate: ItemDate? = nil
  var playCount: Int? = nil
  var userRating: Int? = nil
  var discTitles: [RemoteDiscTitle]? = nil
  var genre: String? = nil
  var genres: [RemoteName]? = nil
  /// The edition's name, such as "Deluxe Edition" (OpenSubsonic).
  var version: String? = nil
  var recordLabels: [RemoteName]? = nil
  var releaseTypes: [String]? = nil
  /// When the album was marked as a favourite.
  var starred: String? = nil
  /// When the album was last played (OpenSubsonic).
  var played: String? = nil
  /// The server's sort name (OpenSubsonic), for the Title sort's range label.
  var sortName: String? = nil

  var artistName: String { displayArtist?.nonEmpty ?? artist ?? "" }
  var artistCredit: ArtistCredit {
    ArtistCredit(name: artistName, artists: artists ?? [], legacyArtistID: artistId)
  }
  var artworkID: String { coverArt ?? id }
  var genreNames: [String] { genres?.compactMap { $0.name?.nonEmpty } ?? genre.flatMap(\.nonEmpty).map { [$0] } ?? [] }

  var releaseYear: Int? {
    originalReleaseDate?.year ?? releaseDate?.year ?? year
  }

  var chronologicalReleaseKey: (Int, Int, Int) {
    (
      originalReleaseDate?.year ?? releaseDate?.year ?? year ?? Int.max,
      originalReleaseDate?.month ?? releaseDate?.month ?? 13,
      originalReleaseDate?.day ?? releaseDate?.day ?? 32
    )
  }
}

/// A genre or a record label.
struct RemoteName: Decodable, Hashable, Sendable {
  let name: String?
}

struct RemoteDiscTitle: Decodable, Hashable, Sendable {
  let disc: Int
  let title: String
  var coverArt: String? = nil
}

struct RemoteArtist: Decodable, Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  var albumCount: Int? = nil
  var coverArt: String? = nil
  var artistImageUrl: String? = nil
  var genre: String? = nil

  var isVariousArtists: Bool {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
      .caseInsensitiveCompare("Various Artists") == .orderedSame
  }
}

struct RemotePlaylist: Decodable, Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  var songCount: Int? = nil
  var duration: Int? = nil
  var changed: String? = nil
  var coverArt: String? = nil
  var owner: String? = nil
  var entry: [RemoteSong]? = nil

  var songs: [RemoteSong] { entry ?? [] }
}

struct RemotePlayQueue: Decodable, Hashable, Sendable {
  var current: String? = nil
  var position: Int? = nil
  var changed: String? = nil
  var changedBy: String? = nil
  var currentIndex: Int? = nil
  var entry: [RemoteSong]? = nil

  var songs: [RemoteSong] { entry ?? [] }

  var resolvedCurrentIndex: Int {
    if let currentIndex, songs.indices.contains(currentIndex) {
      return currentIndex
    }
    if let current, let index = songs.firstIndex(where: { $0.id == current }) {
      return index
    }
    return 0
  }

  var wasWrittenByThisCoda: Bool {
    changedBy?.caseInsensitiveCompare(NavidromeConfiguration.clientName) == .orderedSame
  }

  var continueTitle: String {
    changedBy?.nonEmpty.map { "Continue from \($0)" } ?? "Continue from Another Device"
  }

  var savedAt: Date? { LibraryRangeLabel.parseDate(changed) }

  var handoffIdentity: String {
    ([changed ?? "", changedBy ?? "", current ?? "", String(position ?? 0)] + songs.map(\.id))
      .joined(separator: "|")
  }
}

struct RemoteBookmark: Decodable, Hashable, Sendable {
  var position: Int? = nil
  var comment: String? = nil
  var created: String? = nil
  var changed: String? = nil
  var entry: RemoteSong? = nil
}

struct ItemDate: Decodable, Hashable, Sendable {
  var year: Int? = nil
  var month: Int? = nil
  var day: Int? = nil
}

struct AlbumPage: Hashable, Sendable {
  let album: RemoteAlbum
  let songs: [RemoteSong]
  /// Derived once per loaded page; album views read these on every render.
  let discSections: [AlbumDiscSection]
  let showsDiscHeadings: Bool

  init(album: RemoteAlbum, songs: [RemoteSong]) {
    self.album = album
    self.songs = songs
    discSections = Self.discSections(album: album, songs: songs)
    showsDiscHeadings = discSections.count > 1 || discSections.contains { $0.subtitle != nil }
  }

  private static func discSections(
    album: RemoteAlbum,
    songs: [RemoteSong]
  ) -> [AlbumDiscSection] {
    let subtitles = Dictionary(
      (album.discTitles ?? []).map {
        (max(1, $0.disc), $0.title.trimmingCharacters(in: .whitespacesAndNewlines))
      },
      uniquingKeysWith: { first, _ in first }
    )
    var sections: [AlbumDiscSection] = []
    for song in songs {
      let number = max(1, song.discNumber ?? 1)
      if sections.last?.number == number {
        sections[sections.count - 1].songs.append(song)
      } else {
        sections.append(
          AlbumDiscSection(
            number: number,
            subtitle: subtitles[number]?.nonEmpty ?? song.discSubtitle?.nonEmpty,
            songs: [song]
          )
        )
      }
    }
    return sections
  }
}

struct AlbumDiscSection: Identifiable, Hashable, Sendable {
  let number: Int
  let subtitle: String?
  var songs: [RemoteSong]

  var id: Int { number }
  var durationSeconds: Int { songs.reduce(0) { $0 + ($1.duration ?? 0) } }
}

struct ArtistPage: Hashable, Sendable {
  let artist: RemoteArtist
  let albums: [RemoteAlbum]

  /// "1995–2020", or a single year when every dated release shares it.
  var releaseYearSpan: String? {
    let years = albums.compactMap(\.releaseYear).filter { $0 > 0 }
    guard let first = years.min(), let last = years.max() else { return nil }
    return first == last ? "\(first)" : "\(first)–\(last)"
  }

  /// The most common album genres, most frequent first.
  func topGenres(limit: Int = 3) -> [String] {
    var counts: [String: (name: String, count: Int)] = [:]
    for album in albums {
      guard let genre = album.genre?.trimmingCharacters(in: .whitespacesAndNewlines),
        !genre.isEmpty
      else { continue }
      counts[genre.lowercased(), default: (name: genre, count: 0)].count += 1
    }
    return counts.values
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
      .prefix(limit)
      .map { $0.name }
  }
}

struct LibrarySearchResults: Hashable, Sendable {
  let artists: [RemoteArtist]
  let albums: [RemoteAlbum]
  let songs: [RemoteSong]

  static let empty = LibrarySearchResults(artists: [], albums: [], songs: [])

  var isEmpty: Bool {
    artists.isEmpty && albums.isEmpty && songs.isEmpty
  }
}

enum AlbumCollectionKind: String, CaseIterable, Hashable, Sendable {
  case recentlyAdded
  case recentReleases
  case topRated
  case mostPlayed
  case recentlyPlayed
  case alphabetical

  var title: String {
    switch self {
    case .recentlyAdded: "Recently Added"
    case .recentReleases: "Recent Releases"
    case .topRated: "Top Rated"
    case .mostPlayed: "Most Played"
    case .recentlyPlayed: "Recently Played"
    case .alphabetical: "Albums"
    }
  }

  var sortTitle: String {
    switch self {
    case .alphabetical: "Title"
    default: title
    }
  }

  var apiValue: String {
    switch self {
    case .recentlyAdded: "newest"
    case .recentReleases: "byYear"
    case .topRated: "highest"
    case .mostPlayed: "frequent"
    case .recentlyPlayed: "recent"
    case .alphabetical: "alphabeticalByName"
    }
  }
}

enum ArtistCollectionKind: String, CaseIterable, Hashable, Sendable {
  case recentlyAdded
  case alphabetical

  var title: String {
    switch self {
    case .recentlyAdded: "Recently Added Artists"
    case .alphabetical: "Artists"
    }
  }

  var sortTitle: String {
    switch self {
    case .recentlyAdded: "Recently Added"
    case .alphabetical: "Name"
    }
  }
}

extension QueueEntry {
  static func remoteSong(
    _ song: RemoteSong,
    streamURL: URL,
    cover: CoverReference?
  ) -> QueueEntry {
    QueueEntry(
      sourceID: song.id,
      url: streamURL,
      cover: cover,
      title: song.title,
      artist: song.artistName,
      album: song.albumName,
      albumID: song.albumId,
      trackNumber: song.track,
      discNumber: song.discNumber,
      discSubtitle: song.discSubtitle,
      durationSeconds: song.duration ?? 0,
      formatDescription: song.technicalSummary,
      albumArtist: song.albumArtistName,
      artists: song.artistCredit.artists,
      albumArtists: song.albumArtists ?? [],
      isCompilation: song.isCompilation,
      replayGain: song.replayGain
    )
  }
}

extension String {
  /// The string, or nil when it is empty.
  var nonEmpty: String? { isEmpty ? nil : self }
}
