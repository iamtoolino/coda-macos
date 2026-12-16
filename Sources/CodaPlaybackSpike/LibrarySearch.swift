import Foundation
import Observation

/// The toolbar's search field.
@MainActor
@Observable
final class LibrarySearch {
  var query = ""
  /// The field has the keyboard.
  var fieldIsFocused = false
  /// Else the system shows a magnifier.
  var fieldIsOpen: Bool { fieldIsFocused || !query.isEmpty }
  /// Counts ⌘F.
  private(set) var focusRequests = 0
  /// Counts Return in the field.
  private(set) var submits = 0

  /// Counts `end()`: the field lets the keyboard go.
  private(set) var ends = 0

  func requestFocus() { focusRequests += 1 }
  func submit() { submits += 1 }

  /// An empty field takes the results away.
  func end() {
    query = ""
    ends += 1
  }

  /// What is searched for: spaces alone are no search.
  var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// What "Show All" lists.
enum SearchKind: Hashable, Sendable {
  case artists
  case albums
  case songs

  var title: String {
    switch self {
    case .artists: "Artists"
    case .albums: "Albums"
    case .songs: "Songs"
    }
  }
}

enum SearchFacts {
  /// Without regard to case or accents.
  static func isExact(_ name: String, _ query: String) -> Bool {
    let needle = BrowserFacts.fold(query)
    return !needle.isEmpty && BrowserFacts.fold(name) == needle
  }

  /// The server finds nothing for a single byte.
  static func isTooShortForServer(_ text: String) -> Bool { text.utf8.count < 2 }

  /// Artists with a word that starts with the letter, as the server matches words; first those whose name does.
  static func artists(_ artists: [RemoteArtist], withLetter letter: String, limit: Int) -> [RemoteArtist] {
    let letter = BrowserFacts.fold(letter)
    let first = artists.filter { BrowserFacts.fold($0.name).hasPrefix(letter) }
    let others = artists.filter { artist in
      let words = BrowserFacts.fold(artist.name).split(separator: " ")
      return words.dropFirst().contains { $0.hasPrefix(letter) } && words.first?.hasPrefix(letter) != true
    }
    return Array((first + others).prefix(limit))
  }

  /// What Return opens (REQ-LIB-8): an exact artist or album, else the first artist, album or song's album.
  static func topResult(_ results: LibrarySearchResults, query: String) -> LibraryRoute? {
    if let artist = results.artists.first(where: { isExact($0.name, query) }) { return .artist(artist.id) }
    if let album = results.albums.first(where: { isExact($0.name, query) }) { return .album(album.id) }
    if let artist = results.artists.first { return .artist(artist.id) }
    if let album = results.albums.first { return .album(album.id) }
    return results.songs.lazy.compactMap { $0.albumId?.nonEmpty }.first.map { .album($0) }
  }
}
