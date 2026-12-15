import SwiftUI

/// What plays, as Now Playing's Up Next shows it (BP-UI-13): the album around the current song, the whole playlist, or
/// the songs between two albums.
struct UpNextRun {
  enum Kind: Equatable {
    case album
    case playlist(String)
    case songs
  }

  let kind: Kind
  let entries: [QueueEntry]
  let rows: QueueRows

  init(queue: [QueueEntry], currentIndex: Int?, playlistName: String?) {
    let current = currentIndex ?? 0
    var range = queue.indices
    if let playlistName {
      kind = .playlist(playlistName)
    } else {
      // Songs outside album blocks belong together; a block stands alone.
      var runs: [(range: Range<Int>, isAlbum: Bool)] = []
      for group in queueGroups(queue) {
        let start = runs.last?.range.upperBound ?? 0
        let end = start + group.entries.count
        if !group.isAlbumBlock, let last = runs.last, !last.isAlbum {
          runs[runs.count - 1].range = last.range.lowerBound..<end
        } else {
          runs.append((start..<end, group.isAlbumBlock))
        }
      }
      let run = runs.first { $0.range.contains(current) }
      range = run?.range ?? range
      kind = run?.isAlbum == true ? .album : .songs
    }
    entries = Array(queue[range])
    rows = QueueRows(upNext: entries, isAlbum: kind == .album, next: queue[safe: range.upperBound]?.id)
  }

  var albumID: String? { kind == .album ? AlbumSequenceResolver.normalizedAlbumID(entries.first?.albumID) : nil }

  var title: String? {
    switch kind {
    case .album: entries.first?.album.nonEmpty
    case .playlist(let name): name
    case .songs: nil
    }
  }

  /// `album`: what the server says of it, once known.
  func label(album: RemoteAlbum?) -> String {
    switch kind {
    case .album: album.flatMap { ReleaseKind($0).label } ?? "Album"
    case .playlist: "Playlist"
    case .songs: "Up Next"
    }
  }

  /// "1998 · 12 songs · 30m".
  func facts(album: RemoteAlbum?) -> String {
    [
      kind == .album ? album?.releaseYear.map(String.init) : nil,
      countLabel(entries.count, "song"),
      formatCollectionDuration(entries.reduce(0) { $0 + $1.durationSeconds }).nonEmpty,
    ].compactMap { $0 }.joined(separator: " · ")
  }
}

/// The run's name over its songs, which are the queue column's list (BP-QG-2).
struct UpNext: View {
  /// Where the list's rows start and end.
  private static let rowInset: CGFloat = 16
  private static let headingHeight: CGFloat = 45
  let run: UpNextRun
  let album: RemoteAlbum?
  let openAlbum: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 5) {
        heading
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(run.facts(album: album))
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(CodaInk.secondary)
            .lineLimit(1)
          Spacer(minLength: 0)
          if let albumID = run.albumID {
            NowPlayingStars(albumID: albumID, album: album)
          }
        }
      }
      .padding(.horizontal, Self.rowInset)
      .padding(.bottom, 12)
      Divider()
        .padding(.horizontal, Self.rowInset)
      QueueList(upNext: run, album: album)
    }
  }

  private var heading: some View {
    let label = run.label(album: album)
    return VStack(alignment: .leading, spacing: 6) {
      CapsHeading(label)
        .foregroundStyle(CodaInk.secondary)
      if let title = run.title {
        let text = Text(title)
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(CodaInk.primary)
          .lineLimit(1)
        if let albumID = run.albumID {
          Button { openAlbum(albumID) } label: { text }
            .buttonStyle(.plain)
            .help("Show \(title)")
        } else {
          text.help(title)
        }
      }
    }
    // Also without a title, so another run doesn't move the list (REQ-UI-7).
    .frame(height: Self.headingHeight, alignment: .bottom)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel([label, run.title].compactMap { $0 }.joined(separator: ", "))
    .accessibilityAddTraits(.isHeader)
    .accessibilityActions {
      if let albumID = run.albumID { Button("Show Album") { openAlbum(albumID) } }
    }
  }
}

/// The playing album's stars. They can't be set before its rating is known.
struct NowPlayingStars: View {
  @EnvironmentObject private var session: AppSession
  @Environment(ThemeModel.self) private var theme
  let albumID: String
  let album: RemoteAlbum?

  var body: some View {
    RatingStars(
      rating: album.flatMap(session.rating(for:)) ?? 0, isUpdating: session.isUpdatingAlbumRating || album == nil,
      accent: theme.nowPlaying
    ) { rating in
      Task { await session.updateAlbumRating(rating, forAlbumID: albumID, fallback: album?.userRating) }
    }
    .fixedSize()
  }
}
