import SwiftUI

/// The player beside Up Next, or alone when there is no room for both. Sizes follow the window only, so nothing moves
/// when the song changes (REQ-UI-7).
struct NowPlayingLayout: Equatable {
  static let margin: CGFloat = 40
  static let gap: CGFloat = 64
  static let maximumCover: CGFloat = 600
  /// Narrower, the titles under the cover would be cut too early beside Up Next.
  static let minimumCoverBesideUpNext: CGFloat = 360
  static let upNextWidths: ClosedRange<CGFloat> = 336...440
  /// Title, artist, seek line, times and buttons under the cover.
  static let underCover: CGFloat = 184

  let coverSize: CGFloat
  /// nil: no Up Next.
  let upNextWidth: CGFloat?

  init(size: CGSize) {
    let height = size.height - 2 * Self.margin - Self.underCover
    let width = size.width - 2 * Self.margin
    let beside = width - Self.gap - Self.upNextWidths.lowerBound
    if beside >= Self.minimumCoverBesideUpNext {
      coverSize = max(180, min(height, beside, Self.maximumCover).rounded(.down))
      upNextWidth = min(width - Self.gap - coverSize, Self.upNextWidths.upperBound).rounded(.down)
    } else {
      coverSize = max(180, min(height, width, Self.maximumCover).rounded(.down))
      upNextWidth = nil
    }
  }
}

struct NowPlayingView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var presentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  /// Worked out only for another queue or song, not for each change of the volume.
  @State private var run: UpNextRun?
  /// The playing album, once known.
  @State private var album: RemoteAlbum?

  private struct RunKey: Equatable {
    let queue: Int
    let currentIndex: Int?
  }

  private struct AlbumRequest: Hashable {
    let albumID: String?
    let sessionID: UUID?
  }

  var body: some View {
    // Measured: the cover takes the room the window leaves.
    GeometryReader { geometry in
      if let entry = player.currentEntry, let run {
        page(entry, run: run, layout: NowPlayingLayout(size: geometry.size))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(Rectangle())
          // Hidden, it still lies over the page.
          .dropDestination(for: QueueDropItem.self, isEnabled: presentation.isPresented) { items, _ in playNext(items) }
          .playbackFailureNote(bottomPadding: 4)
      }
    }
    .onChange(of: RunKey(queue: player.queueRevision, currentIndex: player.currentIndex), initial: true) {
      run = UpNextRun(queue: player.queue, currentIndex: player.currentIndex, playlistName: player.playlistName)
    }
    .task(id: AlbumRequest(albumID: player.currentEntry?.albumID, sessionID: session.activeSessionID)) {
      guard let albumID = player.currentEntry?.albumID else {
        album = nil
        return
      }
      album = session.cachedAlbumMetadata(id: albumID)
      guard album == nil else { return }
      let loaded = await session.albumMetadata(id: albumID)
      if !Task.isCancelled { album = loaded }
    }
    .focusedSceneValue(\.nowPlayingAlbum, album?.id == player.currentEntry?.albumID ? album : nil)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Now Playing")
  }

  private func page(_ entry: QueueEntry, run: UpNextRun, layout: NowPlayingLayout) -> some View {
    let album = album?.id == entry.albumID ? album : nil
    return HStack(alignment: .top, spacing: NowPlayingLayout.gap) {
      VStack(alignment: .leading, spacing: 0) {
        NowPlayingCover(entry: entry)
          .frame(width: layout.coverSize, height: layout.coverSize)
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(entry.title)
              .font(.system(size: 26, weight: .bold))
              .foregroundStyle(CodaInk.primary)
              .lineLimit(1)
              .help(entry.title)
              .frame(maxWidth: .infinity, alignment: .leading)
              .accessibilityAddTraits(.isHeader)
            // Beside Up Next they are in its heading.
            if layout.upNextWidth == nil, entry.albumID != nil { AlbumMarks(album: album, accent: theme.nowPlaying) }
          }
          .frame(height: 31)
          NowPlayingCredit(
            entry: entry,
            // Beside Up Next the album's name is in its heading.
            namesAlbum: layout.upNextWidth == nil || run.kind != .album,
            year: layout.upNextWidth == nil ? album?.releaseYear : nil)
          .frame(height: 21)
        }
        .padding(.top, 16)
        NowPlayingControls()
          .frame(height: 112, alignment: .bottom)
      }
      .frame(width: layout.coverSize)
      // Only while it is open: the player glides from the page's middle to its place beside the list, and back.
      if let width = layout.upNextWidth, presentation.isPresented {
        UpNext(run: run, album: album) { navigation.open(.album($0)) }
          .frame(width: width, height: layout.coverSize + NowPlayingLayout.underCover)
      }
    }
  }

  private func playNext(_ items: [QueueDropItem]) {
    guard let currentIndex = player.currentIndex else { return }
    let order = player.queueEntryIDs
    let dragged = queueDraggedEntryIDs(items, order: order)
    guard dragged.isEmpty else { return player.playNext(entryIDs: dragged) }
    Task {
      await session.insert(libraryItems: libraryDropItems(items), before: order[safe: currentIndex + 1], into: player)
    }
  }
}

/// A click goes back to the library.
private struct NowPlayingCover: View {
  @EnvironmentObject private var presentation: NowPlayingPresentationController
  @Environment(ThemeModel.self) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let entry: QueueEntry

  var body: some View {
    Button { presentation.dismiss() } label: { cover }
      .buttonStyle(.plain)
      .accessibilityLabel(entry.album.nonEmpty ?? entry.title)
      .accessibilityHint("Goes back to the library")
      .overlay(alignment: .top) { hint }
  }

  private var cover: some View {
    ZStack {
      if let artwork = theme.nowPlayingArtwork {
        CoverPicture(image: artwork)
          .id(ObjectIdentifier(artwork))
          .transition(.opacity)
      } else {
        // Until the theme is ready, and when there is no cover.
        ArtworkImage(url: entry.cover?.nowPlayingURL)
      }
    }
    .fadesWithTheme(theme.playing)
    .shadow(color: .black.opacity(0.4), radius: 22, y: 12)
    .contentShape(Rectangle())
  }

  @ViewBuilder
  private var hint: some View {
    if presentation.showsDismissHint {
      Label("Click the cover or press Esc to go back", systemImage: "chevron.down")
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: Capsule())
        .padding(.top, 14)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
    }
  }
}

/// "Artist", or "Artist · Album · Year". The album is cut first.
private struct NowPlayingCredit: View {
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  let entry: QueueEntry
  let namesAlbum: Bool
  let year: Int?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      ArtistCreditView(credit: entry.artistCredit) { navigation.open(.artist($0)) }
        .fontWeight(.semibold)
        .foregroundStyle(theme.nowPlaying.text)
        .tint(theme.nowPlaying.text)
        .fadesWithTheme(theme.nowPlaying)
        .layoutPriority(1)
      if namesAlbum, !entry.album.isEmpty {
        let line = [entry.album, year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        Group {
          if !entry.artist.isEmpty { Text(" · ") }
          if let albumID = entry.albumID {
            Button(line) { navigation.open(.album(albumID)) }
              .buttonStyle(.plain)
              .help("Show \(entry.album)")
              .accessibilityAddTraits(.isLink)
          } else {
            Text(line)
          }
        }
        .foregroundStyle(CodaInk.secondary)
      }
    }
    .font(.system(size: 17))
    .lineLimit(1)
  }
}

/// The seek line as wide as the cover, the times beneath it, and ⏮ ⏯ ⏭.
private struct NowPlayingControls: View {
  @EnvironmentObject private var player: PlayerController
  @Environment(ThemeModel.self) private var theme
  @State private var previewPosition: Double?

  var body: some View {
    VStack(spacing: 0) {
      PlaybackSeekBar(
        timeline: player.timeline, finishedLength: nil, isPlaying: player.isPlaying, isBuffering: player.isBuffering,
        songID: player.currentEntry?.id, accent: theme.nowPlaying, previewPosition: $previewPosition,
        seek: player.seek, lineCentre: 12, thickness: 4
      )
      .frame(height: 19)
      NowPlayingTimes(timeline: player.timeline, previewPosition: previewPosition)
        .frame(height: 14)
      PlaybackTransportControls(playSize: 36, playFrame: 56, sideSize: 24, sideFrame: 44, spacing: 38)
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
    }
    .onChange(of: player.currentEntry?.id) { previewPosition = nil }
  }
}

/// Its own view, so only it redraws with the time.
private struct NowPlayingTimes: View {
  @ObservedObject var timeline: PlaybackTimeline
  let previewPosition: Double?

  var body: some View {
    HStack {
      Text(formatDuration(Int(previewPosition ?? timeline.snapshot.position)))
        .foregroundStyle(previewPosition == nil ? CodaInk.secondary : CodaInk.primary)
      Spacer()
      Text(formatDuration(Int(timeline.snapshot.duration)))
        .foregroundStyle(CodaInk.secondary)
    }
    .font(.system(size: 12).monospacedDigit())
    // The seek line says both.
    .accessibilityHidden(true)
  }
}
