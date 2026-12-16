import Foundation

/// Home's words.
enum HomeFacts {
  /// "Sunset Mission · today · 1/8": when it was last played, and the song an unfinished album waits at.
  static func readout(
    _ album: RemoteAlbum, place: AlbumResumeCoordinator.Place?, now: Date = .now, calendar: Calendar = .current
  ) -> String {
    [
      album.name,
      lastPlay(album, now: now, calendar: calendar),
      place.map { place in
        album.songCount.map { "\(place.point.index + 1)/\($0)" } ?? "song \(place.point.index + 1)"
      },
    ].compactMap { $0 }.joined(separator: " · ")
  }

  /// The readout for VoiceOver, which has no pointer (REQ-UI-8). The cover itself says the name.
  static func spokenReadout(
    _ album: RemoteAlbum, place: AlbumResumeCoordinator.Place?, now: Date = .now, calendar: Calendar = .current
  ) -> String {
    [
      lastPlay(album, now: now, calendar: calendar).map { "Played \($0)" },
      place.map { "Song \($0.point.index + 1)" + (album.songCount.map { " of \($0)" } ?? "") },
    ].compactMap { $0 }.joined(separator: ", ")
  }

  private static func lastPlay(_ album: RemoteAlbum, now: Date, calendar: Calendar) -> String? {
    ServerDate.parse(album.played).map { AlbumFacts.relative($0, now: now, calendar: calendar) }
  }

  static func favouriteReadout(_ album: RemoteAlbum) -> String {
    [album.name, AlbumFacts.artistAndYear(album).nonEmpty].compactMap { $0 }.joined(separator: " · ")
  }
}

/// Home's measures for the width between its margins. Gaps never stretch and no cover is cut.
struct HomeLayout: Equatable {
  static let wallRows = 2
  static let wallGap: CGFloat = 12
  static let heroToWall: CGFloat = 32
  static let shelfGap: CGFloat = 20
  static let favouriteRows = 2
  static let favouriteColumnGap: CGFloat = 16
  static let favouriteRowGap: CGFloat = 12
  static let playlistColumnGap: CGFloat = 36

  private static let smallestTile: CGFloat = 76
  private static let largestTile: CGFloat = 104
  /// From this many on, a wider page first lets the covers grow.
  private static let steadyColumns = 10
  /// The big cover ends where the wall's second row does: the wall's heading (24 and 12) and the gap between its rows.
  private static let heroOverTiles: CGFloat = 48

  let heroSize: CGFloat
  let wallTile: CGFloat
  let wallColumns: Int
  let shelfCover: CGFloat
  let shelfColumns: Int
  let favouriteCover: CGFloat
  let favouriteColumns: Int
  let playlistColumns: Int
  let playlistRows: Int

  init(contentWidth: CGFloat) {
    (wallTile, wallColumns) = Self.wall(contentWidth)
    heroSize = 2 * wallTile + Self.heroOverTiles
    (shelfColumns, shelfCover) = Self.filledRow(contentWidth, largest: 160, gap: Self.shelfGap, fewest: 1)
    (favouriteColumns, favouriteCover) = Self.filledRow(contentWidth, largest: 104, gap: Self.favouriteColumnGap, fewest: 4)
    let isWide = contentWidth >= 660
    playlistColumns = isWide ? 2 : 1
    playlistRows = isWide ? 3 : 4
  }

  /// Covers of 76, as many as fit, up to ten; then the ten grow with the big cover up to 104; then more come.
  private static func wall(_ width: CGFloat) -> (tile: CGFloat, columns: Int) {
    func columns(_ tile: CGFloat) -> Int {
      max(1, Int((width - 2 * tile - heroOverTiles - heroToWall + wallGap) / (tile + wallGap)))
    }
    let fitting = columns(smallestTile)
    if fitting < steadyColumns { return (smallestTile, fitting) }
    let count = CGFloat(steadyColumns)
    let grown = ((width - heroOverTiles - heroToWall - (count - 1) * wallGap) / (count + 2)).rounded(.down)
    return grown <= largestTile ? (grown, steadyColumns) : (largestTile, columns(largestTile))
  }

  /// The fewest covers no larger than `largest` that fill the row.
  private static func filledRow(_ width: CGFloat, largest: CGFloat, gap: CGFloat, fewest: Int) -> (Int, CGFloat) {
    let columns = max(fewest, Int(((width + gap) / (largest + gap)).rounded(.up)))
    return (columns, ((width - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down))
  }
}
