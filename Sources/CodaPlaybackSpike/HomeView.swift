import SwiftUI

/// What Home shows, each list nil until the server has answered.
struct HomeLists: Equatable {
  var recent: [RemoteAlbum]?
  var newest: [RemoteAlbum]?
  var favourites: [RemoteAlbum]?
  var playlists: [RemotePlaylist]?

  var isComplete: Bool { recent != nil && newest != nil && favourites != nil && playlists != nil }

  var isEmpty: Bool {
    [recent, newest, favourites].allSatisfy { $0?.isEmpty == true } && playlists?.isEmpty == true
  }
}

struct HomeView: View {
  /// Two pages and more of Recently Played, with the big cover and the playing album.
  private static let recentLimit = 40
  private static let newestLimit = 24
  private static let favouriteLimit = 48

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
    .onChange(of: session.albumChanges) {
      if !session.isUpdatingAlbums { Task { await loadFavourites() } }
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
      // One that loses its mark leaves at once; a new one comes once the server has it.
      let favourites = (lists.favourites ?? []).filter(session.isFavourite)
      if !favourites.isEmpty { Favourites(albums: favourites, layout: layout) }
      if let playlists = lists.playlists, !playlists.isEmpty { Playlists(playlists: playlists, layout: layout) }
    }
  }

  // MARK: Loading

  /// Each list on its own: one the server can't answer empties none of the others.
  private func load() async {
    errorMessage = nil
    async let recent: Void = loadRecent()
    async let newest: Void = loadNewest()
    async let favourites: Void = loadFavourites()
    async let playlists: Void = loadPlaylists()
    _ = await (recent, newest, favourites, playlists)
    if !Task.isCancelled { hasRead = true }
  }

  private func loadRecent() async {
    await read(\.recent) { try await $0.albums(.recentlyPlayed, size: Self.recentLimit) }
  }

  private func loadNewest() async {
    await read(\.newest) { try await $0.albums(.recentlyAdded, size: Self.newestLimit) }
  }

  private func loadFavourites() async {
    let changes = session.albumChanges
    let albums = await read(\.favourites) { try await $0.albums(.favourites, size: Self.favouriteLimit) }
    if let albums { session.takeMarks(of: albums, since: changes) }
  }

  private func loadPlaylists() async {
    await read(\.playlists) { try await $0.playlists() }
  }

  /// The server's answer; nil when there is none or a newer one is there.
  @discardableResult
  private func read<Item: Equatable & Sendable>(
    _ list: WritableKeyPath<HomeLists, [Item]?>, _ read: (NavidromeClient) async throws -> [Item]
  ) async -> [Item]? {
    guard let request = session.sessionRequestContext() else { return nil }
    let number = reads[list, default: (0, 0)].began + 1
    reads[list, default: (0, 0)].began = number
    do {
      let items = try await read(request.client)
      guard !Task.isCancelled, session.isCurrent(request), number > reads[list, default: (0, 0)].answered else { return nil }
      reads[list, default: (0, 0)].answered = number
      session.homeLists[keyPath: list] = items
      if lists != session.homeLists { lists = session.homeLists }
      return items
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return nil }
      errorMessage = error.localizedDescription
      return nil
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
  @State private var restedID: String?
  @State private var glow: Color?

  var body: some View {
    // Looked up, so an album that leaves from under the pointer is no longer named.
    let rested = restedID.flatMap { id in ([last] + earlier).first { $0.id == id } }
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
        title: "Recently Played", readout: rested.map { HomeFacts.readout($0, place: albumResume.places[$0.id]) },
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
    ) { rests in
      if rests { restedID = album.id } else if restedID == album.id { restedID = nil }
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

/// Two rows of small covers without text, the newest mark first (REQ-LIB-9).
private struct Favourites: View {
  let albums: [RemoteAlbum]
  let layout: HomeLayout
  @State private var restedID: String?

  var body: some View {
    PagedSection(
      title: "Favourites", readout: albums.first { $0.id == restedID }.map(HomeFacts.favouriteReadout), count: albums.count,
      pageSize: layout.favouriteColumns * HomeLayout.favouriteRows
    ) { range in
      CoverRows(
        // Turning a page never moves what is under it.
        items: albums[range], rows: albums.count > layout.favouriteColumns ? HomeLayout.favouriteRows : 1,
        columns: layout.favouriteColumns, size: layout.favouriteCover, columnGap: HomeLayout.favouriteColumnGap,
        rowGap: HomeLayout.favouriteRowGap
      ) { album in
        AlbumCoverButton(
          album: album, size: layout.favouriteCover,
          spokenDetail: album.releaseYear.map(String.init) ?? ""
        ) { rests in
          if rests { restedID = album.id } else if restedID == album.id { restedID = nil }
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
  @State private var showsPlay = false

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
      if showsPlay {
        SmallCoverPlayButton(coverSize: Self.coverSize, help: "Play \(playlist.name)") { perform(.play) }
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .onPointerRest { showsPlay = $0 }
    .contextMenu { PlaylistMenuItems(perform: perform) }
    .playlistDragSource(playlist.id)
  }

  private func perform(_ action: QueueAction) { session.perform(action, playlistID: playlist.id, in: player) }
}
