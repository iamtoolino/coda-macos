import SwiftUI

/// An album: its cover and facts at the left, its songs in a system list at the right.
struct AlbumDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  let albumID: String

  @State private var page: AlbumPage?
  @State private var errorMessage: String?
  /// The artist's albums, for the one before and the one after this.
  @State private var artistAlbums: [RemoteAlbum] = []

  var body: some View {
    // In memory, the page is there in its first frame; else what the list that opened it knew.
    let page = page ?? session.cachedAlbumPage(id: albumID)
    let album = page?.album ?? session.openedAlbum(id: albumID)
    Group {
      if let album {
        DetailPageFrame {
          AlbumCover(album: album, play: { play(page, from: 0) }, playNext: { playNext(page) }, addToQueue: { append(page) })
          FactsAndTags(tags: album.genreNames, facts: page.map { AlbumFacts.facts($0) } ?? [])
        } header: {
          AlbumHeader(album: album, showArtist: { navigation.open(.artist($0)) }) { primaryControls(page) }
        } content: {
          if let page {
            AlbumSongList(
              page: page, resumePoint: isCurrent ? nil : resumePoint(in: page),
              play: { play(page, from: $0) },
              playNext: { session.playNext(songs: $0, canonicalAlbumArtworkID: page.album.artworkID, in: player) },
              addToQueue: { session.append(songs: $0, canonicalAlbumArtworkID: page.album.artworkID, to: player) })
          } else {
            placeholder
          }
        }
      } else {
        placeholder
      }
    }
    .navigationTitle(album?.name ?? "Album")
    .focusedSceneValue(
      \.albumPage,
      // The pages beneath are alive too, and only the one on show may answer the menu.
      navigation.path.last == .album(albumID)
        ? AlbumPageActions(previousAlbum: step(by: -1), nextAlbum: step(by: 1), upALevel: upALevel(from: album)) : nil)
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction(perform: refresh))
    .task(id: albumID) { await load() }
  }

  @ViewBuilder
  private var placeholder: some View {
    if let errorMessage {
      LibraryErrorView(title: "Could Not Load Album", message: errorMessage) { Task { await load() } }
    } else {
      LibraryLoadingView(label: "Loading Album…")
    }
  }

  // MARK: Playing

  private var isCurrent: Bool { player.currentEntry?.albumID == albumID }

  private func resumePoint(in page: AlbumPage) -> AlbumResumePoint? {
    albumResume.items.first { $0.album.id == albumID }.flatMap { AlbumResumePoint($0, in: page) }
  }

  @ViewBuilder
  private func primaryControls(_ page: AlbumPage?) -> some View {
    let action = AlbumPrimaryAction(
      isCurrent: isCurrent, isPlaying: player.isPlaying, resumePoint: page.flatMap(resumePoint(in:)))
    PlayMenuButton(title: action.title, symbol: action == .pause ? "pause.fill" : "play.fill", help: help(for: action)) {
      switch action {
      case .play: play(page, from: 0)
      case .resume(let point): play(page, from: point.index, continues: true)
      case .continueQueue: player.play()
      case .pause: player.pause()
      }
    } menu: {
      if action != .play {
        Button("Play from Start", systemImage: "backward.end") { play(page, from: 0) }
      }
      QueueAddItems(playNext: { playNext(page) }, addToQueue: { append(page) })
      if case .resume(let point) = action {
        Button("Add Remaining Songs to Queue", systemImage: "text.badge.plus") {
          append(page, from: point.index, continues: true)
        }
      }
    }
    .disabled(page?.songs.isEmpty != false)
    if case .resume(let point) = action, let changed = point.changed {
      // Whole or not at all.
      ViewThatFits(in: .horizontal) {
        Text(AlbumFacts.relative(changed))
          .font(.system(size: 12))
          .foregroundStyle(CodaInk.secondary)
          .fixedSize()
        Color.clear.frame(width: 0, height: 0)
      }
    }
  }

  private func help(for action: AlbumPrimaryAction) -> String {
    switch action {
    case .play: "Play the album"
    case .resume, .continueQueue: "Continue where it stopped"
    case .pause: "Pause the album"
    }
  }

  /// `continues`: counts as going on with the album even when only its last song is left (BP-AR-1).
  private func play(_ page: AlbumPage?, from index: Int, continues: Bool = false) {
    guard let page else { return }
    session.play(
      songs: page.songs, startAt: index, canonicalAlbumArtworkID: page.album.artworkID,
      albumContinuationID: continues ? albumID : nil, with: player)
  }

  private func playNext(_ page: AlbumPage?) {
    guard let page else { return }
    session.playNext(songs: page.songs, canonicalAlbumArtworkID: page.album.artworkID, in: player)
  }

  private func append(_ page: AlbumPage?, from index: Int = 0, continues: Bool = false) {
    guard let page else { return }
    session.append(
      songs: Array(page.songs[index...]), canonicalAlbumArtworkID: page.album.artworkID,
      albumContinuationID: continues ? albumID : nil, to: player)
  }

  // MARK: Steps

  private func upALevel(from album: RemoteAlbum?) -> (@MainActor () -> Void)? {
    guard let artist = album?.artistCredit.artists.first else { return nil }
    return { navigation.open(.artist(artist.id)) }
  }

  private func neighbour(_ offset: Int) -> RemoteAlbum? {
    guard let index = artistAlbums.firstIndex(where: { $0.id == albumID }) else { return nil }
    let neighbour = index + offset
    return artistAlbums.indices.contains(neighbour) ? artistAlbums[neighbour] : nil
  }

  private func step(by offset: Int) -> (@MainActor () -> Void)? {
    guard let album = neighbour(offset) else { return nil }
    return {
      session.noteOpenedAlbum(album)
      navigation.replaceAlbum(with: album.id, direction: offset)
    }
  }

  // MARK: Loading

  private func refresh() {
    let album = page?.album
    session.forgetAlbumPage(id: albumID)
    if let artist = album?.artistCredit.artists.first { session.forgetArtistPage(id: artist.id) }
    Task {
      await session.refreshArtwork(id: album?.artworkID ?? albumID)
      await load()
    }
  }

  private func load() async {
    errorMessage = nil
    if let known = session.cachedAlbumPage(id: albumID) {
      page = known
      if let artist = known.album.artistCredit.artists.first {
        artistAlbums = session.cachedArtistPage(id: artist.id)?.albums ?? artistAlbums
      }
    }
    if let album = session.openedAlbum(id: albumID) { await showTheme(of: album) }
    do {
      guard let loaded = try await session.readAlbumPage(id: albumID) else { return }
      if page != loaded { page = loaded }
      await showTheme(of: loaded.album)
      await loadNeighbours(of: loaded.album)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func showTheme(of album: RemoteAlbum) async {
    await theme.showAlbumPage(albumID: albumID, cover: session.cover(id: album.artworkID))
  }

  /// The albums around this one are read ahead, so stepping through them shows each at once.
  private func loadNeighbours(of album: RemoteAlbum) async {
    guard let artist = album.artistCredit.artists.first,
      let albums = await session.artistPage(id: artist.id)?.albums, !Task.isCancelled
    else { return }
    artistAlbums = albums
    for album in [neighbour(1), neighbour(-1)].compactMap({ $0 }) {
      _ = await session.albumPage(id: album.id)
      guard !Task.isCancelled else { return }
      if let cover = session.artworkURL(id: album.artworkID, purpose: .hero) {
        _ = await ArtworkImageCache.shared.image(for: cover)
      }
    }
  }
}

// MARK: Cover and header

private struct AlbumCover: View {
  @EnvironmentObject private var session: AppSession
  let album: RemoteAlbum
  let play: () -> Void
  let playNext: () -> Void
  let addToQueue: () -> Void

  var body: some View {
    ArtworkImage(
      url: session.artworkURL(id: album.artworkID, purpose: .hero),
      interimURL: session.artworkURL(id: album.artworkID))
      .aspectRatio(1, contentMode: .fit)
      .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
      .albumDragSource(album.id)
      .contextMenu {
        AlbumMenuItems(album: album, play: play, playNext: playNext, addToQueue: addToQueue)
      }
      .accessibilityElement()
      .accessibilityLabel(album.name)
      .accessibilityAddTraits(.isImage)
  }
}

private struct AlbumHeader<PrimaryControls: View>: View {
  @EnvironmentObject private var session: AppSession
  @Environment(ThemeModel.self) private var theme
  let album: RemoteAlbum
  let showArtist: (String) -> Void
  @ViewBuilder let primaryControls: PrimaryControls

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DetailPageTitle(text: album.name)
      ArtistCreditView(credit: album.artistCredit, openArtist: showArtist)
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(theme.page.text)
        .tint(theme.page.text)
        .fadesWithTheme(theme.page)
        .lineLimit(1)
        .padding(.top, 2)
      Text(AlbumFacts.headerLine(album))
        .accessibilityLabel(AlbumFacts.headerLine(album, spoken: true))
        .font(.system(size: 13))
        .foregroundStyle(CodaInk.secondary)
        .lineLimit(1)
        .padding(.top, 6)
      HStack(spacing: 10) {
        primaryControls
        Spacer(minLength: 8)
        RatingStars(rating: session.rating(for: album) ?? 0, isUpdating: session.isUpdatingAlbumRating) { rating in
          Task { await session.updateAlbumRating(rating, forAlbumID: album.id, fallback: album.userRating) }
        }
      }
      .padding(.top, 16)
    }
  }
}

// MARK: Songs

private struct AlbumSongList: View {
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  let page: AlbumPage
  let resumePoint: AlbumResumePoint?
  let play: (Int) -> Void
  let playNext: ([RemoteSong]) -> Void
  let addToQueue: ([RemoteSong]) -> Void
  @State private var selection: Set<String> = []
  @State private var pointer = RowPointer<String>()

  var body: some View {
    List(selection: $selection) {
      ForEach(page.discSections) { disc in
        if page.showsDiscHeadings { heading(disc) }
        ForEach(disc.songs) { song in row(song) }
      }
    }
    .listStyle(.sidebar)
    .scrollContentBackground(.hidden)
    .environment(\.defaultMinListRowHeight, AlbumSongRow.height)
    .contentMargins(.bottom, pageFootMargin, for: .scrollContent)
    // The sidebar style has the system's rounded selection and no separators, and insets its rows: the numbers start
    // under the title.
    .padding(.leading, -14)
    .contextMenu(forSelectionType: String.self) { ids in
      menu(for: songs(ids))
    } primaryAction: { ids in
      primaryAction(ids)
    }
    .passesSpaceToPlayback()
    .clearsSelection(isEmpty: selection.isEmpty) { selection = [] }
  }

  private func heading(_ disc: AlbumDiscSection) -> some View {
    DiscSectionHeading(
      number: disc.number, subtitle: disc.subtitle, durationSeconds: disc.durationSeconds,
      ink: AnyShapeStyle(CodaInk.secondary)
    )
    .padding(.top, disc.number == page.discSections.first?.number ? 0 : 10)
    .frame(maxWidth: .infinity)
    .contentShape(Rectangle())
    .draggable(QueueDropItem.library(.albumDisc(page.album.id, discNumber: disc.number)))
    .dragConfiguration(.codaInternal())
    .contextMenu { QueueAddItems(playNext: { playNext(disc.songs) }, addToQueue: { addToQueue(disc.songs) }) }
    .listRowInsets(EdgeInsets())
    .selectionDisabled()
  }

  private func row(_ song: RemoteSong) -> some View {
    AlbumSongRow(
      song: song,
      namesArtist: page.album.isCompilation == true,
      isSelected: selection.contains(song.id),
      isPlaying: player.currentEntry?.sourceID == song.id ? player.isPlaying : nil,
      savedPlace: song.id == resumePoint?.songID ? resumePoint?.progress : nil
    )
    .notesPointer(pointer, song.id)
    .accessibilityAction(named: "Play") { play(song.id) }
    // The list drags every selected row, so each carries only itself and its place.
    .draggable(
      QueueDropItem.library(
        .song(song.id, canonicalAlbumArtworkID: page.album.artworkID, listIndex: page.songs.firstIndex(of: song))))
    .dragConfiguration(.codaInternal())
    .listRowInsets(EdgeInsets())
    .tag(song.id)
  }

  @ViewBuilder
  private func menu(for songs: [RemoteSong]) -> some View {
    if let first = songs.first {
      Button("Play", systemImage: "play") { play(first.id) }
      QueueAddItems(playNext: { playNext(songs) }, addToQueue: { addToQueue(songs) })
      if let artist = first.artistCredit.artists.first {
        Divider()
        Button("Show Artist", systemImage: "person") { navigation.open(.artist(artist.id)) }
      }
    }
  }

  /// Return plays the first selected song, a double-click the song it hit.
  private func primaryAction(_ ids: Set<String>) {
    if let hit = pointer.doubleClicked(in: ids) {
      selection = [hit]
      play(hit)
    } else if let first = songs(ids).first {
      play(first.id)
    }
  }

  private func play(_ songID: String) {
    guard let index = page.songs.firstIndex(where: { $0.id == songID }) else { return }
    play(index)
  }

  private func songs(_ ids: Set<String>) -> [RemoteSong] { page.songs.filter { ids.contains($0.id) } }
}

private struct AlbumSongRow: View {
  static let height: CGFloat = 32
  @Environment(ThemeModel.self) private var theme
  let song: RemoteSong
  let namesArtist: Bool
  let isSelected: Bool
  /// Nil when another song is the current one.
  let isPlaying: Bool?
  /// The share of the album before this song, when the user left the album here.
  let savedPlace: Double?

  var body: some View {
    let ink = RowInk(isSelected: isSelected)
    HStack(spacing: 16) {
      Group {
        if let isPlaying {
          CurrentTrackGlyph(isPlaying: isPlaying).foregroundStyle(ink(theme.page.fill))
        } else if let savedPlace {
          ProgressPie(progress: savedPlace, size: 12).foregroundStyle(ink(theme.page.fill))
        } else {
          Text(song.track.map(String.init) ?? "–").foregroundStyle(ink(CodaInk.tertiary))
        }
      }
      .font(.system(size: 11).monospacedDigit())
      .frame(width: 22, alignment: .trailing)
      HStack(spacing: 10) {
        Text(song.title)
          .foregroundStyle(ink(isPlaying != nil ? theme.page.text : CodaInk.primary))
          .layoutPriority(1)
        if namesArtist {
          Text(song.artistName)
            .font(.system(size: 13))
            .foregroundStyle(ink(CodaInk.secondary))
        }
        Spacer(minLength: 0)
        Text(formatDuration(song.duration ?? 0))
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(ink(CodaInk.secondary))
          .layoutPriority(2)
      }
      .lineLimit(1)
      .font(.system(size: 15))
    }
    .fadesWithTheme(theme.page)
    .frame(height: Self.height)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      [
        song.track.map { "Song \($0)" }, song.title, namesArtist ? song.artistName : nil,
        spokenDuration(song.duration ?? 0),
      ].compactMap { $0 }.joined(separator: ", "))
    .accessibilityValue(isPlaying.map { $0 ? "Playing" : "Paused" } ?? (savedPlace == nil ? "" : "Saved place"))
  }
}
