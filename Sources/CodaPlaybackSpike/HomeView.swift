import SwiftUI

/// What Home shows, each list nil until the server has answered.
struct HomeLists: Equatable {
  var recent: [RemoteAlbum]?
  var newest: [RemoteAlbum]?
  var bestNew: [RemoteAlbum]?
  var playlists: [RemotePlaylist]?

  var isComplete: Bool { recent != nil && newest != nil && bestNew != nil && playlists != nil }

  var isEmpty: Bool {
    [recent, newest, bestNew].allSatisfy { $0?.isEmpty == true } && playlists?.isEmpty == true
  }
}

struct HomeView: View {
  /// Two pages and more of Recently Played, with the big cover and the playing album.
  private static let recentLimit = 40
  private static let newestLimit = 24

  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var queueHandoff: QueueHandoffCoordinator
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  let resetToken: UUID?

  @State private var lists: HomeLists?
  @State private var errorMessage: String?
  @State private var hasRead = false
  /// Each list's newest read and the newest that has answered: an older answer never replaces a newer one.
  @State private var reads: [PartialKeyPath<HomeLists>: (began: Int, answered: Int)] = [:]

  var body: some View {
    // Coming back, Home is there at once and then asks the server again.
    let lists = lists ?? session.homeLists
    Group {
      if lists.isEmpty {
        EmptyLibraryView()
      } else if !hasRead, !lists.isComplete {
        // All at once, so no list pushes another down.
        LibraryLoadingView(label: "Loading Home…")
      } else if lists == HomeLists() {
        LibraryErrorView(title: "Couldn't Load Home", message: errorMessage ?? "") { Task { await load() } }
      } else {
        page(lists)
      }
    }
    .navigationTitle("Home")
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        Task { await load() }
        Task { await queueHandoff.refreshRemoteQueue() }
        Task { await albumResume.refresh() }
      }
    )
    .task(id: PageRead(resetToken: resetToken, reloads: session.libraryChanges)) { await load() }
    .onChange(of: session.savedPlaylistCount) { Task { await loadPlaylists() } }
    // A new rating changes Best New.
    .onChange(of: session.isUpdatingAlbumRating) {
      if !session.isUpdatingAlbumRating { Task { await loadBestNew() } }
    }
    .afterPlays { await loadRecent() }
  }

  private func page(_ lists: HomeLists) -> some View {
    LibraryPage(spacing: 30) { width in
      let layout = HomeLayout(contentWidth: width)
      // The queue column and the playback controls show the playing album already.
      let recent = (lists.recent ?? []).filter { $0.id != player.currentEntry?.albumID }
      if let last = recent.first {
        RecentlyPlayed(last: last, earlier: Array(recent.dropFirst()), layout: layout)
      }
      if let newest = lists.newest, !newest.isEmpty { NewInLibrary(albums: newest, layout: layout) }
      if let bestNew = lists.bestNew, !bestNew.isEmpty { BestNew(albums: bestNew, layout: layout) }
      if let playlists = lists.playlists, !playlists.isEmpty { Playlists(playlists: playlists, layout: layout) }
    }
  }

  // MARK: Loading

  /// Each list on its own: one the server can't answer empties none of the others.
  private func load() async {
    errorMessage = nil
    async let recent: Void = loadRecent()
    async let newest: Void = loadNewest()
    async let bestNew: Void = loadBestNew()
    async let playlists: Void = loadPlaylists()
    _ = await (recent, newest, bestNew, playlists)
    if !Task.isCancelled { hasRead = true }
  }

  private func loadRecent() async {
    await read(\.recent) { try await $0.albums(.recentlyPlayed, size: Self.recentLimit) }
  }

  private func loadNewest() async {
    await read(\.newest) { try await $0.albums(.recentlyAdded, size: Self.newestLimit) }
  }

  private func loadBestNew() async {
    await read(\.bestNew) { try await $0.bestNewAlbums() }
  }

  private func loadPlaylists() async {
    await read(\.playlists) { try await $0.playlists() }
  }

  private func read<Item: Equatable & Sendable>(
    _ list: WritableKeyPath<HomeLists, [Item]?>, _ read: (NavidromeClient) async throws -> [Item]
  ) async {
    guard let request = session.sessionRequestContext() else { return }
    let number = reads[list, default: (0, 0)].began + 1
    reads[list, default: (0, 0)].began = number
    do {
      let items = try await read(request.client)
      guard !Task.isCancelled, session.isCurrent(request), number > reads[list, default: (0, 0)].answered else { return }
      reads[list, default: (0, 0)].answered = number
      session.homeLists[keyPath: list] = items
      if lists != session.homeLists { lists = session.homeLists }
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      errorMessage = error.localizedDescription
    }
  }
}

// MARK: Recently Played

/// The last played album as one big cover, the ones before it as a wall of two rows beside it.
private struct RecentlyPlayed: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @Environment(ThemeModel.self) private var theme
  let last: RemoteAlbum
  let earlier: [RemoteAlbum]
  let layout: HomeLayout
  @State private var hoveredID: String?
  @State private var glow: Color?

  var body: some View {
    // Looked up, so an album that leaves from under the pointer is no longer named.
    let hovered = hoveredID.flatMap { id in ([last] + earlier).first { $0.id == id } }
    HStack(alignment: .top, spacing: HomeLayout.heroToWall) {
      cover(last, size: layout.heroSize)
        .background {
          let shape = CodaCover.shape(for: layout.heroSize)
          ZStack {
            if let glow { shape.fill(.black).shadow(color: glow.opacity(0.45), radius: 32, y: 14) }
            shape.fill(.black).shadow(color: .black.opacity(0.55), radius: 14, y: 10)
          }
        }
      PagedSection(
        title: "Recently Played", readout: hovered.map { HomeFacts.readout($0, place: albumResume.places[$0.id]) },
        count: earlier.count, pageSize: layout.wallColumns * HomeLayout.wallRows
      ) { range in
        CoverRows(
          items: earlier[range], rows: HomeLayout.wallRows, columns: layout.wallColumns, size: layout.wallTile,
          columnGap: HomeLayout.wallGap, rowGap: HomeLayout.wallGap
        ) { cover($0, size: layout.wallTile) }
      }
    }
    .task(id: last.artworkID) {
      let color = await theme.coverTheme(session.cover(id: last.artworkID))?.fill
      if !Task.isCancelled { glow = color }
    }
  }

  private func cover(_ album: RemoteAlbum, size: CGFloat) -> some View {
    AlbumCoverButton(
      album: album, size: size, resumes: true,
      spokenDetail: HomeFacts.spokenReadout(album, place: albumResume.places[album.id])
    ) { isInside in
      if isInside { hoveredID = album.id } else if hoveredID == album.id { hoveredID = nil }
    }
  }
}

// MARK: Shelves

private struct NewInLibrary: View {
  let albums: [RemoteAlbum]
  let layout: HomeLayout

  var body: some View {
    PagedSection(title: "New in Library", count: albums.count, pageSize: layout.shelfColumns) { range in
      HStack(alignment: .top, spacing: HomeLayout.shelfGap) {
        ForEach(albums[range]) { album in
          AlbumTile(album: album, size: layout.shelfCover, detail: album.artistName)
        }
      }
    }
  }
}

/// Two rows of small covers without text or badges: each album is rated 4 or 5.
private struct BestNew: View {
  let albums: [RemoteAlbum]
  let layout: HomeLayout
  @State private var hoveredID: String?

  var body: some View {
    PagedSection(
      title: "Best New", readout: albums.first { $0.id == hoveredID }.map(HomeFacts.bestNewReadout), count: albums.count,
      pageSize: layout.bestNewColumns * HomeLayout.bestNewRows
    ) { range in
      CoverRows(
        // Turning a page never moves what is under it.
        items: albums[range], rows: albums.count > layout.bestNewColumns ? HomeLayout.bestNewRows : 1,
        columns: layout.bestNewColumns, size: layout.bestNewCover, columnGap: HomeLayout.bestNewColumnGap,
        rowGap: HomeLayout.bestNewRowGap
      ) { album in
        AlbumCoverButton(
          album: album, size: layout.bestNewCover, showsRating: false,
          spokenDetail: album.releaseYear.map(String.init) ?? ""
        ) { isInside in
          if isInside { hoveredID = album.id } else if hoveredID == album.id { hoveredID = nil }
        }
      }
    }
  }
}

private struct Playlists: View {
  let playlists: [RemotePlaylist]
  let layout: HomeLayout

  var body: some View {
    let rows = layout.playlistRows
    PagedSection(title: "Playlists", count: playlists.count, pageSize: layout.playlistColumns * rows) { range in
      HStack(alignment: .top, spacing: HomeLayout.playlistColumnGap) {
        ForEach(0..<layout.playlistColumns, id: \.self) { column in
          // Each column fills from top to bottom.
          VStack(spacing: 4) {
            ForEach(playlists[range].dropFirst(column * rows).prefix(rows)) { PlaylistRow(playlist: $0) }
          }
          .frame(maxWidth: .infinity, alignment: .top)
        }
      }
    }
  }
}

private struct PlaylistRow: View {
  private static let coverSize: CGFloat = 50
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  let playlist: RemotePlaylist
  @State private var isHovered = false

  var body: some View {
    Button {
      navigation.open(.playlist(playlist.id))
    } label: {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: playlist.coverArt, purpose: .small))
          .frame(width: Self.coverSize, height: Self.coverSize)
        VStack(alignment: .leading, spacing: 2) {
          Text(playlist.name)
            .font(.system(size: 15))
            .foregroundStyle(CodaInk.primary)
          Text(PlaylistFacts.sizeLine(playlist))
            .accessibilityLabel(PlaylistFacts.sizeLine(playlist, spoken: true))
            .font(.system(size: 12))
            .foregroundStyle(CodaInk.secondary)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
      }
      .frame(height: 60)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityAction(named: "Play") { perform(.play) }
    .overlay(alignment: .leading) {
      if isHovered {
        SmallCoverPlayButton(coverSize: Self.coverSize, help: "Play \(playlist.name)") { perform(.play) }
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .contextMenu { PlaylistMenuItems(perform: perform) }
    .playlistDragSource(playlist.id)
  }

  private func perform(_ action: QueueAction) { session.perform(action, playlistID: playlist.id, in: player) }
}
