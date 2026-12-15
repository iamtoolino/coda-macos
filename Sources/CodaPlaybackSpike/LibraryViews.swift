import AppKit
import SwiftUI

private let floatingPlaybackDockScrollClearance: CGFloat = 78
private let trackHighlightHorizontalInset: CGFloat = 12

private struct HomeData {
  let newest: [RemoteAlbum]
  let recentReleases: [RemoteAlbum]
  let recentlyPlayed: [RemoteAlbum]
  let playlists: [RemotePlaylist]
}

struct HomeView: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @EnvironmentObject private var queueHandoff: QueueHandoffCoordinator
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  let resetToken: UUID?

  @State private var isScrolledToTop = false
  private let handoffTarget = "home-top"

  private var revealRequest: UUID? {
    guard navigation.root == .home, navigation.path.isEmpty,
      queueHandoff.continueQueue != nil else { return nil }
    return nowPlayingPresentation.handoffRevealRequest
  }

  private var readyRevealRequest: UUID? {
    guard isScrolledToTop else { return nil }
    return revealRequest
  }

  @State private var data: HomeData?
  @State private var isLoading = false
  @State private var errorMessage: String?

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 26) {
          if let queue = queueHandoff.continueQueue {
            ContinuePlayingCard(queue: queue, action: queueHandoff.continuePlaying)
          }

          if isLoading, data == nil {
            LibraryLoadingView(label: "Loading Home…")
          } else if let errorMessage, data == nil {
            LibraryErrorView(title: "Could Not Load Home", message: errorMessage) {
              Task { await load() }
            }
          }

          if let albums = data?.newest {
            AlbumShelf(title: "Recently Added Albums", albums: albums) {
              navigation.open(.albumCollection(.recentlyAdded))
            }
          }

          if let albums = data?.recentReleases, !albums.isEmpty {
            AlbumShelf(title: "Recent Releases", albums: albums) {
              navigation.open(.albumCollection(.recentReleases))
            }
          }

          if let albums = data?.recentlyPlayed, !albums.isEmpty {
            AlbumShelf(title: "Recently Played", albums: albums) {
              navigation.open(.albumCollection(.recentlyPlayed))
            }
          }

          if !albumResume.items.isEmpty {
            AlbumShelf(
              title: "Continue Listening",
              albums: albumResume.items.map(\.album),
              onMore: nil
            )
          }

          if let playlists = data?.playlists, !playlists.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
              SectionHeading(title: "Playlists")
              ForEach(playlists) { playlist in
                PlaylistHomeRow(playlist: playlist)
              }
            }
          }

          if let errorMessage, data != nil {
            Label(errorMessage, systemImage: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.red)
              .padding(.horizontal, 22)
          }
        }
        .padding(.vertical, 20)
        .padding(.bottom, floatingPlaybackDockScrollClearance)
        .background(NativeScrollIndicators())
        .id(handoffTarget)
      }
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y <= -geometry.contentInsets.top + 1
      } action: { _, isAtTop in
        isScrolledToTop = isAtTop
      }
      .task(id: revealRequest) {
        guard revealRequest != nil else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
          proxy.scrollTo(handoffTarget, anchor: .top)
        }
      }
      .task(id: readyRevealRequest) {
        guard let request = readyRevealRequest else { return }
        nowPlayingPresentation.completeHandoffReveal(request)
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
    .task(id: resetToken) {
      await load()
    }
    .onChange(of: session.savedPlaylistCount) {
      Task { await load() }
    }
  }

  @MainActor
  private func load() async {
    guard let request = session.sessionRequestContext() else { return }
    isLoading = true
    errorMessage = nil
    do {
      async let newestTask = request.client.albums(.recentlyAdded, size: 24)
      async let releasesTask = request.client.albums(.recentReleases, size: 24)
      async let recentTask = request.client.albums(.recentlyPlayed, size: 20)
      async let playlistsTask = request.client.playlists()

      let loadedData = HomeData(
        newest: try await newestTask,
        recentReleases: try await releasesTask,
        recentlyPlayed: try await recentTask,
        playlists: try await playlistsTask
      )
      guard session.isCurrent(request) else { return }
      data = loadedData
    } catch {
      guard session.isCurrent(request) else { return }
      errorMessage = error.localizedDescription
    }
    if session.isCurrent(request) {
      isLoading = false
    }
  }

}

struct SearchView: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  let resetToken: UUID?

  @FocusState private var searchFieldIsFocused: Bool
  @State private var query = ""
  @State private var results = LibrarySearchResults.empty
  @State private var completedQuery: String?
  @State private var isSearching = false
  @State private var loadingSongID: String?
  @State private var errorMessage: String?

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 26) {
        searchField

        if normalizedQuery.count < 2 {
          searchPlaceholder(
            title: "Search your library",
            message: "Find artists, albums, and songs."
          )
        } else if completedQuery == normalizedQuery, results.isEmpty, errorMessage == nil {
          searchPlaceholder(
            title: "No results for “\(normalizedQuery)”",
            message: "Try a different artist, album, or song title."
          )
        } else {
          if !results.artists.isEmpty {
            ArtistShelf(title: "Artists", artists: results.artists, onMore: nil)
          }

          if !results.albums.isEmpty {
            AlbumShelf(title: "Albums", albums: results.albums, onMore: nil)
          }

          if !results.songs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
              SectionHeading(title: "Songs")
                .padding(.bottom, 4)
              ForEach(results.songs) { song in
                SearchSongRow(song: song, isLoading: loadingSongID == song.id) {
                  Task { await play(song) }
                }
                Divider()
                  .padding(.horizontal, 22)
                  .opacity(0.14)
              }
            }
          }
        }

        if let errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.red)
            .padding(.horizontal, 22)
        }
      }
      .padding(.vertical, 20)
      .padding(.bottom, floatingPlaybackDockScrollClearance)
      .background(NativeScrollIndicators())
    }
    .navigationTitle("Search")
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        Task { await performSearch(for: query) }
      }
    )
    .task(id: query) {
      await performSearch(for: query)
    }
    .task(id: SearchFocusRequest(
      resetToken: resetToken,
      isAtRoot: navigation.path.isEmpty,
      browsingIsInteractive: nowPlayingPresentation.phase.browsingIsInteractive
    )) {
      guard navigation.path.isEmpty,
        nowPlayingPresentation.phase.browsingIsInteractive
      else { return }
      await focusSearchField()
    }
    .onExitCommand {
      if query.isEmpty {
        navigation.select(.home)
      } else {
        query = ""
      }
    }
  }

  private var searchField: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(.secondary)

      TextField("Artists, albums, and songs", text: $query)
        .textFieldStyle(.plain)
        .focused($searchFieldIsFocused)
        .submitLabel(.search)

      if isSearching {
        ProgressView()
          .controlSize(.small)
      } else if !query.isEmpty {
        Button("Clear Search", systemImage: "xmark.circle.fill") {
          query = ""
          searchFieldIsFocused = true
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
      }
    }
    .font(.body)
    .padding(.horizontal, 13)
    .frame(maxWidth: 520)
    .frame(height: 38)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
    }
    .padding(.horizontal, 22)
  }

  private var normalizedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @MainActor
  private func focusSearchField() async {
    // Let the field mount before requesting focus. A newer navigation request
    // cancels this task, so an outgoing Search view cannot reclaim focus.
    await Task.yield()
    guard !Task.isCancelled else { return }
    searchFieldIsFocused = true
    await Task.yield()
    guard !Task.isCancelled else { return }
    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
  }

  private struct SearchFocusRequest: Equatable {
    let resetToken: UUID?
    let isAtRoot: Bool
    let browsingIsInteractive: Bool
  }

  @MainActor
  private func performSearch(for rawQuery: String) async {
    let requestedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    isSearching = false
    errorMessage = nil

    guard requestedQuery.count >= 2 else {
      results = .empty
      completedQuery = nil
      return
    }

    var requestedSessionID: UUID?
    do {
      try await Task.sleep(for: .milliseconds(250))
      try Task.checkCancellation()
      guard
        requestedQuery == normalizedQuery,
        let client = session.client,
        let sessionID = session.activeSessionID
      else { return }
      requestedSessionID = sessionID
      isSearching = true
      let loadedResults = try await client.search(requestedQuery)
      try Task.checkCancellation()
      guard requestedQuery == normalizedQuery, session.isCurrentSession(sessionID) else { return }
      results = loadedResults
      completedQuery = requestedQuery
      isSearching = false
    } catch is CancellationError {
      if requestedQuery == normalizedQuery,
        requestedSessionID.map(session.isCurrentSession) ?? true
      {
        isSearching = false
      }
    } catch {
      guard
        requestedQuery == normalizedQuery,
        let requestedSessionID,
        session.isCurrentSession(requestedSessionID)
      else { return }
      isSearching = false
      completedQuery = requestedQuery
      errorMessage = error.localizedDescription
    }
  }

  @MainActor
  private func play(_ song: RemoteSong) async {
    guard
      loadingSongID == nil,
      let client = session.client,
      let sessionID = session.activeSessionID
    else { return }
    loadingSongID = song.id
    defer { loadingSongID = nil }

    do {
      if let albumID = song.albumId, !albumID.isEmpty {
        let page = try await client.album(id: albumID)
        guard session.isCurrentSession(sessionID) else { return }
        let index = page.songs.firstIndex(where: { $0.id == song.id }) ?? 0
        session.play(
          songs: page.songs,
          startAt: index,
          canonicalAlbumArtworkID: page.album.artworkID,
          with: player
        )
      } else {
        guard session.isCurrentSession(sessionID) else { return }
        session.play(songs: [song], with: player)
      }
    } catch {
      guard session.isCurrentSession(sessionID) else { return }
      errorMessage = "Could not play \(song.title): \(error.localizedDescription)"
    }
  }

  private func searchPlaceholder(title: String, message: String) -> some View {
    ContentUnavailableView {
      Label(title, systemImage: "magnifyingglass")
    } description: {
      Text(message)
    }
    .frame(maxWidth: .infinity, minHeight: 360)
  }
}

private struct ArtistsLoadRequest: Hashable {
  let kind: ArtistCollectionKind
  let resetToken: UUID?
}

struct ArtistsView: View {
  @EnvironmentObject private var session: AppSession
  let resetToken: UUID?

  @State private var selectedKind: ArtistCollectionKind
  @State private var artists: [RemoteArtist]?
  @State private var artistIndexByID: [String: Int] = [:]
  /// When each recently added artist's newest album was added, for the titlebar range.
  @State private var addedDates: [String: String] = [:]
  @State private var rangeLabel: String?
  @State private var isLoading = false
  @State private var errorMessage: String?

  init(kind: ArtistCollectionKind, resetToken: UUID?) {
    self.resetToken = resetToken
    _selectedKind = State(initialValue: kind)
  }

  var body: some View {
    Group {
      if isLoading, artists == nil {
        LibraryLoadingView(label: "Loading Artists…")
      } else if let errorMessage, artists == nil {
        LibraryErrorView(title: "Could Not Load Artists", message: errorMessage) {
          Task { await load(selectedKind) }
        }
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(selectedKind.title)
                .font(.title2.bold())
              Spacer(minLength: 12)
              LibrarySortMenu(
                selection: $selectedKind,
                collectionName: "Artists",
                itemName: "Artist"
              )
            }

            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: 145, maximum: 190), spacing: 18)],
              alignment: .leading,
              spacing: 22
            ) {
              ForEach(artists ?? []) { artist in
                ArtistCard(artist: artist)
              }
            }
            .scrollTargetLayout()
          }
          .padding(.horizontal, 22)
          .padding(.top, 18)
          .padding(.bottom, 22)
          .padding(.bottom, floatingPlaybackDockScrollClearance)
          .background(NativeScrollIndicators())
        }
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.2) { ids in
          updateRangeLabel(visibleIDs: ids)
        }
      }
    }
    .libraryRangeToolbar(rangeLabel)
    .navigationTitle(selectedKind.title)
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        Task { await load(selectedKind) }
      }
    )
    .task(id: ArtistsLoadRequest(kind: selectedKind, resetToken: resetToken)) {
      await load(selectedKind)
    }
  }

  /// Names the range of artists on screen once the first row has scrolled under the toolbar.
  private func updateRangeLabel(visibleIDs: [String]) {
    let indices = visibleIDs.compactMap { artistIndexByID[$0] }.sorted()
    let label: String? =
      if let artists, let first = indices.first, first > 0 {
        LibraryRangeLabel.label(
          for: indices.map { artists[$0] }, kind: selectedKind, addedDates: addedDates)
      } else {
        nil
      }
    if label != rangeLabel { rangeLabel = label }
  }

  @MainActor
  private func load(_ requestedKind: ArtistCollectionKind) async {
    guard let client = session.client else { return }
    isLoading = true
    artists = nil
    rangeLabel = nil
    errorMessage = nil
    do {
      let loadedArtists: [RemoteArtist]
      var loadedDates: [String: String] = [:]
      switch requestedKind {
      case .recentlyAdded:
        async let albumsTask = client.allAlbums(.recentlyAdded)
        async let artistsTask = client.artists()
        let entries = recentArtistEntries(
          newestAlbums: try await albumsTask,
          artists: try await artistsTask,
          limit: nil
        )
        loadedArtists = entries.map(\.artist)
        for entry in entries { loadedDates[entry.artist.id] = entry.added }
      case .alphabetical:
        loadedArtists = try await client.artists().sorted {
          $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
      }
      try Task.checkCancellation()
      guard selectedKind == requestedKind else { return }
      artists = loadedArtists
      artistIndexByID = Dictionary(
        loadedArtists.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
      addedDates = loadedDates
    } catch is CancellationError {
      return
    } catch {
      guard selectedKind == requestedKind else { return }
      errorMessage = error.localizedDescription
    }
    if selectedKind == requestedKind {
      isLoading = false
    }
  }
}

private struct AlbumsLoadRequest: Hashable {
  let kind: AlbumCollectionKind
  let resetToken: UUID?
}

struct AlbumsView: View {
  private static let pageSize = 100
  private static let unknownTotalPlaceholderCount = 12

  @EnvironmentObject private var session: AppSession
  let resetToken: UUID?

  @State private var selectedKind: AlbumCollectionKind
  @State private var albumsByIndex: [Int: RemoteAlbum] = [:]
  @State private var totalCount: Int?
  @State private var loadedPrefixCount = 0
  @State private var reachedEnd = false
  @State private var loadGeneration = UUID()
  @State private var loadingPageOffsets: Set<Int> = []
  @State private var failedPageOffsets: Set<Int> = []
  @State private var hasLoadedInitialPage = false
  @State private var isLoading = false
  @State private var errorMessage: String?
  @State private var rangeLabel: String?

  init(kind: AlbumCollectionKind, resetToken: UUID?) {
    self.resetToken = resetToken
    _selectedKind = State(initialValue: kind)
  }

  var body: some View {
    Group {
      if isLoading, !hasLoadedInitialPage {
        LibraryLoadingView(label: "Loading Albums…")
      } else if let errorMessage, !hasLoadedInitialPage {
        LibraryErrorView(title: "Could Not Load Albums", message: errorMessage) {
          Task { await load(selectedKind) }
        }
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              Text(selectedKind.title)
                .font(.title2.bold())
              Spacer(minLength: 12)
              LibrarySortMenu(
                selection: $selectedKind,
                collectionName: "Albums",
                itemName: "Album"
              )
            }

            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: 145, maximum: 200), spacing: 18)],
              alignment: .leading,
              spacing: 22
            ) {
              ForEach(0..<albumSlotCount, id: \.self) { index in
                albumGridItem(at: index)
              }
            }
            .scrollTargetLayout()
          }
          .padding(.horizontal, 22)
          .padding(.top, 18)
          .padding(.bottom, 22)
          .padding(.bottom, floatingPlaybackDockScrollClearance)
          .background(NativeScrollIndicators())
        }
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.2) { indices in
          updateRangeLabel(visibleIndices: indices)
        }
      }
    }
    .libraryRangeToolbar(rangeLabel)
    .navigationTitle(selectedKind.title)
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        Task { await load(selectedKind) }
      }
    )
    .task(id: AlbumsLoadRequest(kind: selectedKind, resetToken: resetToken)) {
      await load(selectedKind)
    }
  }

  /// Names the range of albums on screen once the first row has scrolled under the toolbar;
  /// at the top of the list the page title already says enough.
  private func updateRangeLabel(visibleIndices: [Int]) {
    let sorted = visibleIndices.sorted()
    let label: String? =
      if let first = sorted.first, first > 0 {
        LibraryRangeLabel.label(for: sorted.compactMap { albumsByIndex[$0] }, kind: selectedKind)
      } else {
        nil
      }
    if label != rangeLabel { rangeLabel = label }
  }

  @MainActor
  private func load(_ requestedKind: AlbumCollectionKind) async {
    guard let request = session.sessionRequestContext() else { return }
    let generation = UUID()
    loadGeneration = generation
    isLoading = true
    albumsByIndex = [:]
    totalCount = nil
    loadedPrefixCount = 0
    reachedEnd = false
    loadingPageOffsets = [0]
    failedPageOffsets = []
    hasLoadedInitialPage = false
    errorMessage = nil
    do {
      let page = try await request.client.albumPage(
        requestedKind,
        size: Self.pageSize,
        offset: 0
      )
      try Task.checkCancellation()
      guard selectedKind == requestedKind, generation == loadGeneration,
        session.isCurrent(request)
      else { return }
      apply(page, at: 0)
      hasLoadedInitialPage = true
    } catch is CancellationError {
      return
    } catch {
      guard selectedKind == requestedKind, generation == loadGeneration,
        session.isCurrent(request)
      else { return }
      errorMessage = error.localizedDescription
    }
    if selectedKind == requestedKind, generation == loadGeneration {
      loadingPageOffsets.remove(0)
      isLoading = false
    }
  }

  private var albumSlotCount: Int {
    if let totalCount {
      return totalCount
    }
    return loadedPrefixCount + (reachedEnd ? 0 : Self.unknownTotalPlaceholderCount)
  }

  @ViewBuilder
  private func albumGridItem(at index: Int) -> some View {
    if let album = albumsByIndex[index] {
      AlbumCard(album: album)
    } else {
      let offset = pageOffset(containing: index)
      AlbumLoadingCard(
        showsRetry: failedPageOffsets.contains(offset),
        retryAction: {
          requestPage(at: offset, generation: loadGeneration)
        }
      )
      .onAppear {
        requestPage(at: offset, generation: loadGeneration)
      }
    }
  }

  private func pageOffset(containing index: Int) -> Int {
    if totalCount == nil {
      return loadedPrefixCount
    }
    return max(0, index / Self.pageSize) * Self.pageSize
  }

  @MainActor
  private func requestPage(at offset: Int, generation: UUID) {
    // A lazy grid cell may disappear while the user drags the scrollbar. The page
    // remains useful, so let the collection own this task rather than the cell.
    Task { @MainActor in
      await loadPage(at: offset, generation: generation)
    }
  }

  @MainActor
  private func loadPage(at offset: Int, generation: UUID) async {
    guard generation == loadGeneration, hasLoadedInitialPage,
      !reachedEnd || offset < loadedPrefixCount,
      albumsByIndex[offset] == nil,
      !loadingPageOffsets.contains(offset),
      let request = session.sessionRequestContext()
    else { return }

    loadingPageOffsets.insert(offset)
    failedPageOffsets.remove(offset)
    defer {
      if generation == loadGeneration {
        loadingPageOffsets.remove(offset)
      }
    }
    do {
      let page = try await request.client.albumPage(
        selectedKind,
        size: Self.pageSize,
        offset: offset
      )
      try Task.checkCancellation()
      guard generation == loadGeneration, session.isCurrent(request) else { return }
      apply(page, at: offset)
    } catch is CancellationError {
      return
    } catch let error as URLError where error.code == .cancelled {
      return
    } catch {
      guard generation == loadGeneration, session.isCurrent(request) else { return }
      failedPageOffsets.insert(offset)
    }
  }

  private func apply(_ page: RemoteAlbumPage, at offset: Int) {
    for (pageIndex, album) in page.albums.enumerated() {
      albumsByIndex[offset + pageIndex] = album
    }
    while albumsByIndex[loadedPrefixCount] != nil {
      loadedPrefixCount += 1
    }
    if let pageTotalCount = page.totalCount {
      totalCount = pageTotalCount
      reachedEnd = loadedPrefixCount >= pageTotalCount
    } else if page.albums.count < Self.pageSize {
      reachedEnd = true
    }
  }
}

extension View {
  /// The quiet titlebar line in Albums and Artists naming the range on screen, e.g. "Added in
  /// September". Hidden while Now Playing covers the library.
  func libraryRangeToolbar(_ text: String?) -> some View {
    modifier(LibraryRangeToolbar(text: text))
  }
}

private struct LibraryRangeToolbar: ViewModifier {
  let text: String?

  func body(content: Content) -> some View {
    content.toolbar {
      // The item always stays so the line can fade with Now Playing instead of vanishing.
      ToolbarItem(placement: .navigation) {
        LibraryRangeStatus(text: text)
      }
      .sharedBackgroundVisibility(.hidden)
    }
  }
}

/// Fades in with a slight rise when a range appears, cross-fades when it changes, and fades out
/// keeping its last words. Its width stays reserved so the toolbar never shifts.
private struct LibraryRangeStatus: View {
  private static let fade = Animation.easeInOut(duration: 0.22)
  /// Starts with Now Playing and is done before it covers the toolbar area.
  private static let coverFade = Animation.easeInOut(
    duration: NowPlayingPresentationMotion.duration * 0.6)
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  // Observed here rather than passed in: toolbar content applies values handed down from the
  // page only on a later update, which made the line trail the Now Playing transition.
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  let text: String?
  @State private var shownText = ""

  private var isCovered: Bool { nowPlayingPresentation.isPresented }
  private var isVisible: Bool { text != nil && !isCovered }

  var body: some View {
    Text(shownText)
      .font(.system(size: 13))
      .monospacedDigit()
      .foregroundStyle(.white.opacity(0.5))
      .lineLimit(1)
      .truncationMode(.tail)
      .contentTransition(.opacity)
      .opacity(isVisible ? 1 : 0)
      .offset(y: isVisible || reduceMotion ? 0 : 3)
      .animation(Self.fade, value: text == nil)
      .animation(Self.coverFade, value: isCovered)
      .frame(minWidth: 120, alignment: .leading)
      .padding(.leading, 12)
      .allowsHitTesting(false)
      .accessibilityHidden(!isVisible)
      .onChange(of: text, initial: true) { _, newText in
        guard let newText else { return }
        withAnimation(Self.fade) { shownText = newText }
      }
  }
}

private struct AlbumLoadingCard: View {
  let showsRetry: Bool
  let retryAction: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ZStack {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(.secondary.opacity(0.08))
          .aspectRatio(1, contentMode: .fit)
        if showsRetry {
          Button(action: retryAction) {
            Image(systemName: "arrow.clockwise")
              .font(.title3.weight(.medium))
              .frame(width: 34, height: 34)
          }
          .buttonStyle(.borderless)
          .help("Retry loading albums")
        }
      }
      RoundedRectangle(cornerRadius: 3, style: .continuous)
        .fill(.secondary.opacity(0.10))
        .frame(width: 104, height: 14)
      RoundedRectangle(cornerRadius: 3, style: .continuous)
        .fill(.secondary.opacity(0.07))
        .frame(width: 76, height: 12)
    }
    .accessibilityHidden(!showsRetry)
  }
}

struct ArtistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let artistID: String

  @State private var page: ArtistPage?
  @State private var errorMessage: String?
  @State private var isPreparingPlayback = false

  var body: some View {
    Group {
      if let page {
        GeometryReader { geometry in
          ScrollView {
            artistPage(page, availableWidth: geometry.size.width)
              .padding(.bottom, floatingPlaybackDockScrollClearance)
              .background(NativeScrollIndicators())
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Could Not Load Artist", message: errorMessage) {
          Task { await load() }
        }
      } else {
        LibraryLoadingView(label: "Loading Artist…")
      }
    }
    .navigationTitle(page?.artist.name ?? "Artist")
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        let artworkID = page?.artist.coverArt
        Task {
          await session.refreshArtwork(id: artworkID)
          await load()
        }
      }
    )
    .task(id: artistID) {
      await load()
    }
  }

  private func artistPage(_ page: ArtistPage, availableWidth: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      ArtistCodaHero(
        availableWidth: availableWidth,
        page: page,
        artworkURL: artistArtworkURL(page),
        isPreparingPlayback: isPreparingPlayback,
        playAction: { play(page, shuffled: false) },
        queueAction: { queue(page) }
      )

      discographyGrid(
        page.albums,
        title: page.artist.isVariousArtists ? "Compilations" : "Discography",
        availableWidth: availableWidth
      )
    }
  }

  private func discographyGrid(
    _ albums: [RemoteAlbum],
    title: String,
    availableWidth: CGFloat
  ) -> some View {
    let leadingInset: CGFloat = 22
    let trailingInset: CGFloat = 22
    let columns: [GridItem]
    let spacing: CGFloat = 18
    let maximumCardWidth: CGFloat = 200
    let contentWidth = max(0, availableWidth - leadingInset - trailingInset)
    let fittedColumnCount = max(
      1,
      Int((contentWidth + spacing) / (maximumCardWidth + spacing))
    )
    let minimumColumnCount = min(albums.count, 3)
    let columnCount = min(
      albums.count,
      max(minimumColumnCount, fittedColumnCount)
    )
    let cardWidth = min(
      maximumCardWidth,
      (contentWidth - (CGFloat(columnCount - 1) * spacing)) / CGFloat(columnCount)
    )
    columns = Array(
      repeating: GridItem(.fixed(cardWidth), spacing: spacing),
      count: columnCount
    )

    return VStack(alignment: .leading, spacing: 18) {
      Text(title)
        .font(.title2.bold())
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)

      LazyVGrid(
        columns: columns,
        alignment: .leading,
        spacing: 22
      ) {
        ForEach(albums) { album in
          AlbumCard(album: album, showsArtist: false)
        }
      }
    }
    .padding(.leading, leadingInset)
    .padding(.trailing, trailingInset)
    .padding(.bottom, 22)
  }

  private func artistArtworkURL(_ page: ArtistPage) -> URL? {
    session.artworkURL(id: page.artist.coverArt)
  }

  private func play(_ page: ArtistPage, shuffled: Bool) {
    prepareSongs(page) { prepared in
      session.play(
        songs: shuffled ? prepared.songs.shuffled() : prepared.songs,
        canonicalAlbumArtworkIDsBySongID: prepared.canonicalArtworkIDsBySongID,
        with: player
      )
    }
  }

  private func queue(_ page: ArtistPage) {
    prepareSongs(page) { prepared in
      session.append(
        songs: prepared.songs,
        canonicalAlbumArtworkIDsBySongID: prepared.canonicalArtworkIDsBySongID,
        to: player
      )
    }
  }

  private func prepareSongs(
    _ page: ArtistPage,
    action: @escaping @MainActor (PreparedQueueSongs) -> Void
  ) {
    guard !isPreparingPlayback else { return }
    isPreparingPlayback = true
    Task { @MainActor in
      defer { isPreparingPlayback = false }
      guard let sessionID = session.activeSessionID else { return }
      do {
        let prepared = try await session.prepareQueueSongs(for: page.albums)
        guard session.isCurrentSession(sessionID) else { return }
        action(prepared)
      } catch {
        guard session.isCurrentSession(sessionID) else { return }
        player.report(error: error)
      }
    }
  }

  @MainActor
  private func load() async {
    guard let client = session.client else { return }
    errorMessage = nil
    do {
      page = try await client.artist(id: artistID)
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

private struct ArtistCodaHero: View {
  let availableWidth: CGFloat
  let page: ArtistPage
  let artworkURL: URL?
  let isPreparingPlayback: Bool
  let playAction: () -> Void
  let queueAction: () -> Void

  var body: some View {
    HStack(alignment: .center, spacing: metrics.spacing) {
      heroArtwork(size: metrics.artworkSize)

      VStack(alignment: .leading, spacing: 8) {
        Text(page.artist.name)
          .font(.system(size: 32, weight: .bold))
          .lineLimit(1)
          .minimumScaleFactor(0.60)
          .allowsTightening(true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .layoutPriority(1)

        if let subtitle {
          Text(subtitle)
            .font(.title3)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Text(summary)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)

        CollectionPlaybackControls(
          collectionKind: page.artist.isVariousArtists ? "compilation collection" : "artist",
          playAction: playAction,
          queueAction: queueAction
        )
        .disabled(isPreparingPlayback)
        .opacity(isPreparingPlayback ? 0.55 : 1)
        .padding(.top, 8)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.leading, metrics.leadingPadding)
    .padding(.trailing, metrics.trailingPadding)
    .padding(.bottom, 10)
    .frame(height: metrics.height)
    .padding(.bottom, -discographyLift)
  }

  private var metrics: CollectionHeroMetrics {
    CollectionHeroMetrics(width: availableWidth)
  }

  private var subtitle: String? {
    if page.artist.isVariousArtists { return "Compilation collection" }
    let genres = page.topGenres(limit: 2)
    return genres.isEmpty ? nil : genres.joined(separator: " · ")
  }

  /// A compact career line: "1983–2016 · 10 albums".
  private var summary: String {
    [page.releaseYearSpan, countLabel(page.albums.count, "album")]
      .compactMap { $0 }
      .joined(separator: " · ")
  }

  private var discographyLift: CGFloat {
    metrics.height - max(224, metrics.artworkSize + 24)
  }

  /// Artist pictures use softer corners than album covers so the two read differently
  /// without cropping band members, as a circle would.
  private func heroCornerRadius(size: CGFloat) -> CGFloat {
    size * artistPictureCornerRadiusRatio
  }

  private func heroArtwork(size: CGFloat) -> some View {
    ZStack(alignment: .bottom) {
      Ellipse()
        .fill(Color.black.opacity(0.66))
        .frame(width: size * 0.78, height: 28)
        .blur(radius: 11)
        .offset(y: 12)

      Group {
        if page.artist.isVariousArtists {
          RoundedRectangle(cornerRadius: heroCornerRadius(size: size), style: .continuous)
            .fill(.secondary.opacity(0.08))
            .overlay {
              Image(systemName: "square.stack.fill")
                .font(.system(size: size * 0.26, weight: .light))
                .foregroundStyle(.secondary)
            }
            .overlay {
              RoundedRectangle(cornerRadius: heroCornerRadius(size: size), style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
            }
            .accessibilityLabel("Compilation collection")
        } else {
          ArtworkImage(url: artworkURL, cornerRadius: heroCornerRadius(size: size), showsBorder: true)
        }
      }
      .frame(width: size, height: size)
      .scaleEffect(0.98)
      .shadow(
        color: .black.opacity(CollectionHeroArtworkStyle.shadowOpacity),
        radius: CollectionHeroArtworkStyle.shadowRadius,
        y: CollectionHeroArtworkStyle.shadowY
      )
    }
    .frame(width: size + 30, height: size + 36)
    .artistDragSource(page.artist.id)
    .help(page.artist.isVariousArtists ? "Drag compilation albums to queue" : "Drag artist discography to queue")
  }
}

private extension View {
  func artistDragSource(_ artistID: String) -> some View {
    draggable(QueueDropItem.library(.artist(artistID)))
      .dragConfiguration(.codaInternal())
  }

  func albumDragSource(_ albumID: String) -> some View {
    draggable(QueueDropItem.library(.album(albumID)))
      .dragConfiguration(.codaInternal())
  }
}

struct AlbumDetailView: View {
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let albumID: String

  @StateObject private var artworkLoader = AlbumArtworkLoader()
  @State private var page: AlbumPage?
  @State private var errorMessage: String?
  @State private var ratingHighlightTrigger = 0
  @State private var selectedSongIDs: [String] = []
  @State private var selectionAnchorSongID: String?
  @FocusState private var trackListHasFocus: Bool

  var body: some View {
    Group {
      if let page {
        let remainingIDs = remainingSongIDs(in: page)
        GeometryReader { geometry in
          ScrollView {
            ZStack(alignment: .topLeading) {
              Color.clear
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
                .contentShape(Rectangle())
                .onTapGesture {
                  clearTrackSelection()
                  trackListHasFocus = true
                }

              LazyVStack(alignment: .leading, spacing: 0) {
                albumDetailHeader(page: page, availableWidth: geometry.size.width)
                ForEach(page.discSections) { section in
                  if page.showsDiscHeadings {
                    DiscSectionHeading(
                      number: section.number,
                      subtitle: section.subtitle,
                      durationSeconds: section.durationSeconds
                    )
                    .padding(.horizontal, 22)
                    .frame(maxWidth: 840, alignment: .leading)
                    .padding(.top, section.number == page.discSections.first?.number ? 12 : 18)
                    .padding(.bottom, 5)
                    .draggable(
                      QueueDropItem.library(
                        .albumDisc(
                          page.album.id,
                          discNumber: section.number
                        )
                      )
                    ) {
                      LibraryDragPreview(
                        title: "\(page.album.name) Disc \(section.number)",
                        detail: formatDuration(section.durationSeconds)
                      )
                    }
                    .dragConfiguration(.codaInternal())
                    .contextMenu {
                      Button("Add Disc to Queue", systemImage: "text.badge.plus") {
                        session.append(
                          songs: section.songs,
                          canonicalAlbumArtworkID: page.album.artworkID,
                          to: player
                        )
                      }
                    }
                    .help("Drag Disc \(section.number) to the queue")
                    .background {
                      if let firstSong = section.songs.first,
                        remainingIDs.contains(firstSong.id), firstSong.id != resumeSongID {
                        continuationBackground()
                      }
                    }
                  }

                  ForEach(section.songs) { song in
                    if song.id == resumeSongID {
                      continueMarker(song: song, page: page)
                    }
                    SongRow(
                      song: song,
                      isPlaying: player.currentEntry?.sourceID == song.id,
                      playbackActive: player.isPlaying,
                      isCompilation: page.album.isCompilation == true,
                      horizontalPadding: 22,
                      isSelected: selectedSongIDs.contains(song.id),
                      roundsSelectionBottom: remainingIDs.contains(song.id)
                        && song.id == page.songs.last?.id,
                      dragSongIDs: selectedSongIDs.contains(song.id)
                        ? selectedSongIDs : [song.id],
                      canonicalAlbumArtworkID: page.album.artworkID,
                      selectionAction: { modifiers in
                        selectTrack(song.id, in: page, modifiers: modifiers)
                        trackListHasFocus = true
                      }
                    ) {
                      play(song, from: page)
                    }
                    .frame(maxWidth: 840, alignment: .leading)
                    .background {
                      if remainingIDs.contains(song.id) {
                        continuationBackground(isEnd: song.id == page.songs.last?.id)
                      }
                    }
                  }
                }
              }
              .padding(.bottom, 22)
              .padding(.bottom, floatingPlaybackDockScrollClearance)
            }
            .background(NativeScrollIndicators())
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Could Not Load Album", message: errorMessage) {
          Task { await load() }
        }
      } else {
        LibraryLoadingView(label: "Loading Album…")
      }
    }
    .focusable()
    .focused($trackListHasFocus)
    .focusEffectDisabled()
    .onKeyPress(.return) {
      guard let page,
        selectedSongIDs.count == 1,
        let selectedSongID = selectedSongIDs.first,
        let song = page.songs.first(where: { $0.id == selectedSongID })
      else { return .ignored }
      play(song, from: page)
      return .handled
    }
    .onExitCommand { clearTrackSelection() }
    .navigationTitle(page?.album.name ?? "Album")
    .focusedSceneValue(\.albumPage, AlbumPageActions(upALevel: upALevel))
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        let artworkID = page?.album.artworkID ?? albumID
        session.invalidateAlbumMetadata(id: albumID)
        Task {
          await session.refreshArtwork(
            id: artworkID,
            purposes: [.standard, .nowPlaying]
          )
          await load()
        }
      }
    )
    .task(id: albumID) {
      clearTrackSelection()
      await load()
    }
    .onAppear {
      applyLoadedArtwork()
    }
    .onChange(of: navigation.displayedAlbumID) { _, displayedAlbumID in
      guard displayedAlbumID == albumID else { return }
      applyLoadedArtwork()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
    ) { notification in
      guard let window = notification.object as? NSWindow,
        window === NSApp.keyWindow,
        window.title != codaStatusWindowTitle
      else { return }
      applyLoadedArtwork()
    }
  }

  private var upALevel: (@MainActor () -> Void)? {
    guard let artistID = page?.album.artistCredit.artists.first?.id else { return nil }
    return { navigation.open(.artist(artistID)) }
  }

  private var resumeSongID: String? {
    // The current album already has playback controls, including while paused.
    guard player.currentEntry?.albumID != albumID else { return nil }
    return albumResume.items.first { $0.album.id == albumID }?.resumeSongID
  }

  private func remainingSongIDs(in page: AlbumPage) -> Set<String> {
    guard let index = page.songs.firstIndex(where: { $0.id == resumeSongID }) else { return [] }
    return Set(page.songs[index...].map(\.id))
  }

  private func continuationBackground(isStart: Bool = false, isEnd: Bool = false) -> some View {
    UnevenRoundedRectangle(
      topLeadingRadius: isStart ? 8 : 0,
      bottomLeadingRadius: isEnd ? 8 : 0,
      bottomTrailingRadius: isEnd ? 8 : 0,
      topTrailingRadius: isStart ? 8 : 0
    )
    .fill(artworkTreatments.accent.color.opacity(0.10))
    .padding(.horizontal, trackHighlightHorizontalInset)
    .allowsHitTesting(false)
  }

  private func continueMarker(song: RemoteSong, page: AlbumPage) -> some View {
    let remainingIDs = page.songs.drop(while: { $0.id != song.id }).map(\.id)
    return HStack(spacing: 8) {
      Label("RESUME", systemImage: "bookmark.fill")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(artworkTreatments.accent.color)
        .frame(minHeight: 30)
        .contentShape(Rectangle())
        .draggable(
          QueueDropItem.library(
            .songs(remainingIDs, canonicalAlbumArtworkID: page.album.artworkID,
                   albumContinuationID: page.album.id)
          )
        ) {
          LibraryDragPreview(
            title: page.album.name,
            detail: countLabel(remainingIDs.count, "remaining track")
          )
        }
        .dragConfiguration(.codaInternal())
        .help("Drag remaining tracks from \(song.title) to the queue")
      Spacer()
      Button {
        continueAlbum(from: song, page: page, appending: false)
      } label: {
        PlayAlbumQueueIcon()
          .frame(width: 18, height: 18)
          .frame(width: 34, height: 30)
          .contentShape(Rectangle())
      }
      .help("Play album from \(song.title)")
      .accessibilityLabel("Resume album playback")
      Button {
        continueAlbum(from: song, page: page, appending: true)
      } label: {
        Image(systemName: "text.badge.plus")
          .frame(width: 34, height: 30)
          .contentShape(Rectangle())
      }
      .help("Append remaining tracks from \(song.title)")
      .accessibilityLabel("Append remaining tracks")
    }
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .padding(.horizontal, 22)
    .padding(.top, 5)
    .frame(maxWidth: 840, alignment: .leading)
    .background(continuationBackground(isStart: true))
  }

  private func continueAlbum(from song: RemoteSong, page: AlbumPage, appending: Bool) {
    guard let index = page.songs.firstIndex(where: { $0.id == song.id }) else { return }
    if appending {
      session.append(
        songs: Array(page.songs[index...]),
        canonicalAlbumArtworkID: page.album.artworkID,
        albumContinuationID: page.album.id,
        to: player
      )
    } else {
      session.play(
        songs: page.songs,
        startAt: index,
        scrollQueueToCurrent: true,
        canonicalAlbumArtworkID: page.album.artworkID,
        albumContinuationID: page.album.id,
        with: player
      )
    }
  }

  private func selectTrack(
    _ songID: String,
    in page: AlbumPage,
    modifiers: TrackSelectionModifiers
  ) {
    let selection = updatedQueueSelection(
      current: selectedSongIDs,
      anchorIDs: selectionAnchorSongID.map { [$0] } ?? [],
      clickedIDs: [songID],
      ordered: page.songs.map(\.id),
      modifiers: modifiers
    )
    selectedSongIDs = selection.ids
    selectionAnchorSongID = selection.anchorIDs.first
  }

  private func clearTrackSelection() {
    selectedSongIDs = []
    selectionAnchorSongID = nil
  }

  private func albumDetailHeader(page: AlbumPage, availableWidth: CGFloat) -> some View {
    let albumArtworkID = page.album.artworkID
    let artworkURL = session.artworkURL(id: albumArtworkID)
    return AlbumMockupHero(
      availableWidth: availableWidth,
      image: artworkLoader.image,
      fallbackURL: artworkURL,
      title: page.album.name,
      artistCredit: page.album.artistCredit,
      metadata: albumMetadata(page),
      rating: session.rating(for: page.album),
      ratingIsUpdating: session.isUpdatingAlbumRating,
      ratingHighlightTrigger: ratingHighlightTrigger,
      ratingAction: { rating in
        ratingHighlightTrigger &+= 1
        Task {
          await session.updateAlbumRating(
            rating,
            forAlbumID: page.album.id,
            fallback: page.album.userRating
          )
        }
      },
      artistAction: { navigation.open(.artist($0)) },
      playAction: {
        session.play(
          songs: page.songs,
          canonicalAlbumArtworkID: albumArtworkID,
          with: player
        )
      },
      queueAction: {
        session.append(
          songs: page.songs,
          canonicalAlbumArtworkID: albumArtworkID,
          to: player
        )
      },
      queueDragItem: .album(page.album.id)
    )
  }

  private func play(_ song: RemoteSong, from page: AlbumPage) {
    let index = page.songs.firstIndex(where: { $0.id == song.id }) ?? 0
    session.play(
      songs: page.songs,
      startAt: index,
      canonicalAlbumArtworkID: page.album.artworkID,
      with: player
    )
  }

  @MainActor
  private func load() async {
    guard let client = session.client else { return }
    let sessionID = session.activeSessionID
    errorMessage = nil
    do {
      let loadedPage = try await client.album(id: albumID)
      page = loadedPage
      if let sessionID, session.isCurrentSession(sessionID) {
        session.rememberAlbumMetadata(loadedPage.album)
      }
      await artworkLoader.load(
        url: session.artworkURL(id: loadedPage.album.artworkID),
        placeholderIdentity: loadedPage.album.id
      )
      if !Task.isCancelled {
        applyLoadedArtwork()
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func applyLoadedArtwork() {
    guard let album = page?.album,
      navigation.displayedAlbumID == album.id,
      let image = artworkLoader.image
    else { return }
    artworkTreatments.rememberAlbumArtwork(
      image,
      accent: artworkLoader.accent,
      identity: album.id
    )
    artworkTreatments.applyDisplayContext(.album(album.id))
  }
}

struct PlaylistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let playlistID: String

  @State private var playlist: RemotePlaylist?
  @State private var groups: [PlaylistGroup] = []
  @State private var albumMetadata: [String: RemoteAlbum] = [:]
  @State private var errorMessage: String?
  @State private var selectedSongIndices: [Int] = []
  @State private var selectionAnchorSongIndex: Int?
  @FocusState private var trackListHasFocus: Bool

  var body: some View {
    Group {
      if let playlist {
        GeometryReader { geometry in
          ScrollView {
            ZStack(alignment: .topLeading) {
              Color.clear
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
                .contentShape(Rectangle())
                .onTapGesture {
                  clearTrackSelection()
                  trackListHasFocus = true
                }

              LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                  VStack(alignment: .leading, spacing: 5) {
                    Text(playlist.name)
                      .font(.system(size: 30, weight: .bold))
                    Text(
                      "\(countLabel(playlist.songs.count, "track")) · \(formatCollectionDuration(playlist.duration ?? playlist.songs.compactMap(\.duration).reduce(0, +)))"
                    )
                    .foregroundStyle(.secondary)
                  }
                  Spacer()
                  CollectionPlaybackControls(
                    collectionKind: "playlist",
                    playAction: {
                      session.play(songs: playlist.songs, with: player)
                    },
                    queueAction: {
                      session.append(songs: playlist.songs, to: player)
                    }
                  )
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 20)

                let selectedIndexSet = Set(selectedSongIndices)
                ForEach(groups) { group in
                  VStack(alignment: .leading, spacing: 5) {
                    if !group.isStandalone {
                      PlaylistAlbumHeader(group: group, album: albumMetadata[group.albumID ?? ""])
                    }
                    ForEach(group.songs, id: \.index) { indexed in
                      SongRow(
                        song: indexed.song,
                        isPlaying: player.currentEntry?.sourceID == indexed.song.id,
                        playbackActive: player.isPlaying,
                        isStandalone: group.isStandalone,
                        isCompilation: albumMetadata[group.albumID ?? ""]?.isCompilation
                          ?? indexed.song.isCompilation ?? false,
                        isSelected: selectedIndexSet.contains(indexed.index),
                        dragSongIDs: selectedIndexSet.contains(indexed.index)
                          ? selectedSongIndices.compactMap { index in
                            playlist.songs[safe: index]?.id
                          }
                          : [indexed.song.id],
                        selectionAction: { modifiers in
                          selectTrack(
                            indexed.index,
                            in: playlist,
                            modifiers: modifiers
                          )
                          trackListHasFocus = true
                        }
                      ) {
                        session.play(
                          songs: playlist.songs,
                          startAt: indexed.index,
                          with: player
                        )
                      }
                    }
                  }
                  .task(id: [group.albumID ?? "", session.activeSessionID?.uuidString ?? ""]) {
                    await loadAlbumMetadata(group.albumID)
                  }
                }
              }
              .padding(.bottom, 22)
              .padding(.bottom, floatingPlaybackDockScrollClearance)
            }
            .background(NativeScrollIndicators())
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Could Not Load Playlist", message: errorMessage) {
          Task { await load() }
        }
      } else {
        LibraryLoadingView(label: "Loading Playlist…")
      }
    }
    .focusable()
    .focused($trackListHasFocus)
    .focusEffectDisabled()
    .onKeyPress(.return) {
      guard let playlist,
        selectedSongIndices.count == 1,
        let selectedSongIndex = selectedSongIndices.first,
        playlist.songs.indices.contains(selectedSongIndex)
      else { return .ignored }
      session.play(songs: playlist.songs, startAt: selectedSongIndex, with: player)
      return .handled
    }
    .onExitCommand {
      clearTrackSelection()
    }
    .navigationTitle(playlist?.name ?? "Playlist")
    .focusedSceneValue(
      \.codaRefreshAction,
      CodaRefreshAction {
        Task { await load() }
      }
    )
    .task(id: playlistID) {
      clearTrackSelection()
      await load()
    }
  }

  private func selectTrack(
    _ songIndex: Int,
    in playlist: RemotePlaylist,
    modifiers: TrackSelectionModifiers
  ) {
    let selection = updatedQueueSelection(
      current: selectedSongIndices,
      anchorIDs: selectionAnchorSongIndex.map { [$0] } ?? [],
      clickedIDs: [songIndex],
      ordered: Array(playlist.songs.indices),
      modifiers: modifiers
    )
    selectedSongIndices = selection.ids
    selectionAnchorSongIndex = selection.anchorIDs.first
  }

  private func clearTrackSelection() {
    selectedSongIndices = []
    selectionAnchorSongIndex = nil
  }

  @MainActor
  private func loadAlbumMetadata(_ albumID: String?) async {
    guard let albumID else { return }
    // Optional album context must not hide playable playlist tracks.
    guard let album = await session.albumMetadata(id: albumID), !Task.isCancelled else { return }
    albumMetadata[albumID] = album
  }

  @MainActor
  private func load() async {
    guard let client = session.client else { return }
    errorMessage = nil
    do {
      let loadedPlaylist = try await client.playlist(id: playlistID)
      playlist = loadedPlaylist
      groups = playlistGroups(loadedPlaylist.songs)
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

protocol LibrarySortOrder: CaseIterable, Hashable where AllCases: RandomAccessCollection {
  var sortTitle: String { get }
}

extension ArtistCollectionKind: LibrarySortOrder {}
extension AlbumCollectionKind: LibrarySortOrder {}

private struct LibrarySortMenu<Order: LibrarySortOrder>: View {
  @Binding var selection: Order
  let collectionName: String
  let itemName: String

  var body: some View {
    Menu {
      ForEach(Array(Order.allCases), id: \.self) { order in
        Button {
          selection = order
        } label: {
          if selection == order {
            Label(order.sortTitle, systemImage: "checkmark")
          } else {
            Text(order.sortTitle)
          }
        }
      }
    } label: {
      Image(systemName: "line.3.horizontal.decrease")
        .font(.system(size: 18, weight: .semibold))
        .frame(width: 32, height: 32)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("Sort \(collectionName) — \(selection.sortTitle)")
    .accessibilityLabel("\(itemName) order: \(selection.sortTitle)")
  }
}

private struct SectionHeading: View {
  let title: String
  var action: (() -> Void)?

  var body: some View {
    Group {
      if let action {
        Button(action: action) {
          HStack {
            heading
            Spacer()
            Image(systemName: "chevron.right")
              .foregroundStyle(.secondary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        heading
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityAddTraits(.isHeader)
      }
    }
    .padding(.horizontal, 22)
  }

  private var heading: some View {
    Text(title)
      .font(.title2.bold())
      .foregroundStyle(.primary)
  }
}

private struct AlbumShelf: View {
  let title: String
  let albums: [RemoteAlbum]
  let onMore: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      SectionHeading(title: title, action: onMore)
      PagedHorizontalShelf(items: albums, itemWidth: 154) { album, width in
        AlbumCard(album: album)
          .frame(width: width)
      }
    }
  }
}

private struct PagedHorizontalShelf<Item: Identifiable, Card: View>: View
where Item.ID: Hashable {
  let items: [Item]
  let itemWidth: CGFloat
  @ViewBuilder let card: (Item, CGFloat) -> Card

  @State private var leadingItemID: Item.ID?
  @State private var viewportWidth: CGFloat = 0
  @State private var isHovering = false

  private let spacing: CGFloat = 16
  private let horizontalPadding: CGFloat = 22

  var body: some View {
    let width = cardWidth
    ScrollView(.horizontal, showsIndicators: false) {
      LazyHStack(alignment: .top, spacing: spacing) {
        ForEach(items) { item in
          card(item, width)
            .id(item.id)
        }
      }
      .scrollTargetLayout()
      .padding(.leading, horizontalPadding)
    }
    .scrollTargetBehavior(.viewAligned)
    .scrollPosition(id: $leadingItemID, anchor: .leading)
    // The visible row ends at the heading edge, so the next card (one spacing further)
    // is clipped rather than peeking into the margin.
    .padding(.trailing, horizontalPadding)
    .background {
      GeometryReader { geometry in
        Color.clear
          .onAppear {
            viewportWidth = geometry.size.width
          }
          .onChange(of: geometry.size.width) { _, width in
            viewportWidth = width
          }
      }
    }
    .overlay(alignment: .leading) {
      pagingButton(direction: -1)
        .padding(.leading, 7)
    }
    .overlay(alignment: .trailing) {
      pagingButton(direction: 1)
        .padding(.trailing, 7)
    }
    .onHover { isHovering = $0 }
  }

  /// Cards grow from `itemWidth` just enough to fill the row, so it always ends on a whole card.
  private var cardWidth: CGFloat {
    let available = viewportWidth - horizontalPadding * 2
    guard available > itemWidth else { return itemWidth }
    let count = max(1, ((available + spacing) / (itemWidth + spacing)).rounded(.down))
    return (available - (count - 1) * spacing) / count
  }

  private func pagingButton(direction: Int) -> some View {
    Button {
      page(direction: direction)
    } label: {
      Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
        .font(.system(size: 13, weight: .semibold))
        .frame(width: 30, height: 30)
        .background(.ultraThinMaterial, in: Circle())
        .overlay {
          Circle()
            .stroke(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
    }
    .buttonStyle(.plain)
    .focusable(false)
    .opacity(isHovering && canPage(direction: direction) ? 1 : 0)
    .allowsHitTesting(isHovering && canPage(direction: direction))
    .animation(.easeOut(duration: 0.14), value: isHovering)
    .help(direction < 0 ? "Previous" : "Next")
  }

  private func canPage(direction: Int) -> Bool {
    guard items.count > 1 else { return false }
    let index = currentIndex
    return direction < 0 ? index > 0 : index < items.count - 1
  }

  private var currentIndex: Int {
    guard let leadingItemID,
      let index = items.firstIndex(where: { $0.id == leadingItemID })
    else { return 0 }
    return index
  }

  private func page(direction: Int) {
    guard !items.isEmpty else { return }
    let usableWidth = max(cardWidth, viewportWidth - (horizontalPadding * 2))
    let pageSize = max(1, Int(usableWidth / (cardWidth + spacing)))
    let targetIndex = min(
      max(currentIndex + (direction * pageSize), 0),
      items.count - 1
    )
    withAnimation(.snappy(duration: 0.28)) {
      leadingItemID = items[targetIndex].id
    }
  }
}

private struct ArtistShelf: View {
  let title: String
  let artists: [RemoteArtist]
  let onMore: (() -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      SectionHeading(title: title, action: onMore)
      // Same base width as album rows, so all rows pick the same card size as the window resizes.
      PagedHorizontalShelf(items: artists, itemWidth: 154) { artist, width in
        ArtistCard(artist: artist)
          .frame(width: width)
      }
    }
  }
}

private struct AlbumCard: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let album: RemoteAlbum
  var showsArtist = true

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        navigation.open(.album(album.id))
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          ZStack(alignment: .topTrailing) {
            ArtworkImage(
              url: session.artworkURL(id: album.artworkID), cornerRadius: 9
            )
            .aspectRatio(1, contentMode: .fit)

            if let rating = visibleRating, artworkTreatments.showsAlbumRatingLabels {
              AlbumRatingBadge(rating: rating)
            }
          }
          .albumDragSource(album.id)
          .help("Drag album to queue")
          Text(album.name)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      // Outside the card button, so following the artist never also opens the album.
      Group {
        if showsArtist, !album.artistName.isEmpty {
          AlbumCardArtistLine(credit: album.artistCredit) { navigation.open(.artist($0)) }
        } else {
          Text(album.releaseYear.map(String.init) ?? "")
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .albumDragSource(album.id)
    }
  }

  private var visibleRating: Int? {
    guard let rating = session.rating(for: album), (1...5).contains(rating) else { return nil }
    return rating
  }
}

private struct AlbumRatingBadge: View {
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let rating: Int

  private var shape: RoundedRectangle {
    RoundedRectangle(
      cornerRadius: AlbumRatingBadgeStyle.size * 0.31,
      style: .continuous
    )
  }

  var body: some View {
    Text(rating.formatted())
      .font(
        .system(
          size: AlbumRatingBadgeStyle.fontSize,
          weight: AlbumRatingBadgeStyle.fontWeight,
          design: .rounded
        )
      )
      .monospacedDigit()
      .foregroundStyle(.white.opacity(0.94))
      .frame(width: AlbumRatingBadgeStyle.size, height: AlbumRatingBadgeStyle.size)
      .background { materialBackground }
      .overlay {
        shape.strokeBorder(
          LinearGradient(
            colors: [.white.opacity(0.10), .white.opacity(0.025)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 0.6
        )
      }
      .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
      .padding(AlbumRatingBadgeStyle.cornerInset)
  }

  private var materialBackground: some View {
    ZStack {
      shape.fill(.ultraThinMaterial)
      shape.fill(Color.black.opacity(0.68))
      shape.fill(
        artworkTreatments.accent.color.opacity(AlbumRatingBadgeStyle.tintOpacity)
      )
    }
    .clipShape(shape)
  }
}

/// Corner radius of artist pictures relative to their width.
private let artistPictureCornerRadiusRatio: CGFloat = 0.2

private struct ArtistCard: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @State private var imageWidth: CGFloat = 0
  let artist: RemoteArtist

  var body: some View {
    Button {
      navigation.open(.artist(artist.id))
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        ArtworkImage(
          url: session.artworkURL(id: artist.coverArt),
          cornerRadius: max(10, imageWidth * artistPictureCornerRadiusRatio),
          showsBorder: true
        )
          .aspectRatio(1, contentMode: .fit)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { imageWidth = $0 }
          .artistDragSource(artist.id)
          .help("Drag artist discography to queue")
        Text(artist.name)
          .font(.subheadline.weight(.medium))
          .lineLimit(1)
        if let count = artist.albumCount {
          Text(countLabel(count, "album"))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// The artist under an album card, linked like the web UI. On hover the name takes the
/// artwork accent; several linked artists reuse ArtistCreditView; no artist ID stays plain text.
private struct AlbumCardArtistLine: View {
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let credit: ArtistCredit
  let openArtist: (String) -> Void
  @State private var isHovering = false

  var body: some View {
    let linkedIDs = credit.segments.compactMap(\.artistID)
    if linkedIDs.count > 1 {
      ArtistCreditView(credit: credit, openArtist: openArtist)
        .tint(isHovering ? artworkTreatments.accent.color : .secondary)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    } else if let artistID = linkedIDs.first {
      Button { openArtist(artistID) } label: {
        Text(credit.name)
          .foregroundStyle(isHovering ? artworkTreatments.accent.color : .secondary)
      }
      .buttonStyle(.plain)
      .focusable(false)
      .onHover { isHovering = $0 }
      .animation(.easeOut(duration: 0.12), value: isHovering)
      .help("Show \(credit.name)")
      .accessibilityAddTraits(.isLink)
    } else {
      Text(credit.name)
    }
  }
}

private struct PlaylistHomeRow: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  let playlist: RemotePlaylist

  var body: some View {
    Button {
      navigation.open(.playlist(playlist.id))
    } label: {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: playlist.coverArt), cornerRadius: 7)
          .frame(width: 48, height: 48)
        VStack(alignment: .leading, spacing: 2) {
          Text(playlist.name)
            .font(.headline)
          Text(countLabel(playlist.songCount ?? 0, "track"))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Image(systemName: "chevron.right")
          .foregroundStyle(.tertiary)
      }
      .contentShape(Rectangle())
      .padding(.horizontal, 22)
      .padding(.vertical, 5)
    }
    .buttonStyle(.plain)
    .draggable(QueueDropItem.library(.playlist(playlist.id))) {
      LibraryDragPreview(
        title: playlist.name,
        detail: countLabel(playlist.songCount ?? 0, "track")
      )
    }
    .dragConfiguration(.codaInternal())
    .help("Open playlist · Drag playlist to queue")
  }
}

private struct ContinuePlayingCard: View {
  @EnvironmentObject private var session: AppSession
  let queue: RemotePlayQueue
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      let currentSong = queue.songs[safe: queue.resolvedCurrentIndex]
      HStack(spacing: 14) {
        ArtworkImage(
          url: session.artworkURL(id: currentSong?.albumArtworkID),
          cornerRadius: 9
        )
        .frame(width: 76, height: 76)
        VStack(alignment: .leading, spacing: 4) {
          Text(
            queue.changedBy?.isEmpty == false
              ? "Continue from \(queue.changedBy!)" : "Continue Playing"
          )
          .font(.headline)
          Text(currentSong?.title ?? "Saved Queue")
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Text(countLabel(queue.songs.count, "track"))
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        Spacer()
        Image(systemName: "play.circle.fill")
          .font(.system(size: 34))
      }
      .padding(14)
      .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 22)
  }
}

private struct SongRow: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let song: RemoteSong
  let isPlaying: Bool
  let playbackActive: Bool
  var isStandalone = false
  var isCompilation = false
  var horizontalPadding: CGFloat = 22
  var isSelected = false
  var roundsSelectionBottom = false
  var dragSongIDs: [String] = []
  var canonicalAlbumArtworkID: String? = nil
  var selectionAction: ((TrackSelectionModifiers) -> Void)?
  let action: () -> Void

  var body: some View {
    interactiveRow
      .accessibilityAddTraits(.isButton)
      .accessibilityAction {
        if let selectionAction {
          selectionAction([])
        } else {
          action()
        }
      }
      .accessibilityAction(named: "Play") { action() }
      .draggable(
        QueueDropItem.library(
          dragSongIDs.count > 1
            ? .songs(
              dragSongIDs,
              canonicalAlbumArtworkID: canonicalAlbumArtworkID
            )
            : .song(
              song.id,
              canonicalAlbumArtworkID: canonicalAlbumArtworkID
            )
        )
      ) {
        LibraryDragPreview(
          title: dragSongIDs.count > 1 ? "\(dragSongIDs.count) tracks" : rowTitle,
          detail: dragSongIDs.count > 1 ? "" : formatDuration(song.duration ?? 0)
        )
      }
      .dragConfiguration(.codaInternal())
      .help(selectionAction == nil ? "Drag track to queue" : "Double-click to play · Drag to queue")
  }

  @ViewBuilder
  private var interactiveRow: some View {
    if let selectionAction {
      rowContent
        .onTapGesture {
          selectionAction(currentTrackSelectionModifiers())
        }
        .simultaneousGesture(
          TapGesture(count: 2)
            .onEnded { action() }
        )
    } else {
      rowContent
        .onTapGesture(perform: action)
    }
  }

  private var rowContent: some View {
    Group {
      if isStandalone {
        TrackListStandaloneLabel(
          artworkURL: session.artworkURL(id: song.albumArtworkID),
          title: song.title,
          artist: song.artistName,
          durationSeconds: song.duration ?? 0,
          isCurrent: isPlaying,
          isPlaying: playbackActive,
          accent: artworkTreatments.accent.color
        )
      } else {
        HStack(spacing: 12) {
          Group {
            if isPlaying {
              CurrentTrackGlyph(isPlaying: playbackActive)
            } else if let track = song.track {
              Text(String(track))
                .monospacedDigit()
            } else {
              Text("–")
            }
          }
          .font(.caption)
          .foregroundStyle(isPlaying ? artworkTreatments.accent.color : Color.secondary)
          .frame(width: 34, alignment: .trailing)
          TrackRowLabel(
            title: song.title,
            artist: song.artistName,
            isCompilation: isCompilation,
            titleColor: isPlaying ? artworkTreatments.accent.color : .primary
          )
          Spacer()
          Text(formatDuration(song.duration ?? 0))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
    }
    .contentShape(Rectangle())
    .padding(.horizontal, horizontalPadding)
    .padding(.vertical, 7)
    .background {
      if isSelected {
        UnevenRoundedRectangle(
          topLeadingRadius: 0,
          bottomLeadingRadius: roundsSelectionBottom ? 8 : 0,
          bottomTrailingRadius: roundsSelectionBottom ? 8 : 0,
          topTrailingRadius: 0
        )
        .fill(Color.primary.opacity(0.075))
        .padding(.horizontal, trackHighlightHorizontalInset)
      }
    }
  }

  private var rowTitle: String {
    isCompilation && !song.artistName.isEmpty ? "\(song.artistName) — \(song.title)" : song.title
  }
}

private struct LibraryDragPreview: View {
  let title: String
  let detail: String

  var body: some View {
    HStack(spacing: 10) {
      Text(title)
        .lineLimit(1)
        .foregroundStyle(Color.white)
      Text(detail)
        .font(.caption.monospacedDigit())
        .foregroundStyle(Color.white.opacity(0.68))
    }
    .fixedSize(horizontal: true, vertical: false)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color(white: 0.14))
    }
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
    }
  }
}

struct DiscSectionHeading: View {
  let number: Int
  let subtitle: String?
  let durationSeconds: Int
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 6 : 8) {
      Text("Disc \(number)")
        .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
        .textCase(.uppercase)

      if let subtitle, !subtitle.isEmpty {
        Text(subtitle)
          .font(compact ? .caption2 : .caption)
          .lineLimit(1)
      }

      Spacer(minLength: 8)

      if durationSeconds > 0 {
        Text(formatCollectionDuration(durationSeconds))
          .font((compact ? Font.caption2 : Font.caption).monospacedDigit())
      }
    }
    .foregroundStyle(.secondary)
    .accessibilityElement(children: .combine)
  }
}

private struct SearchSongRow: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var artworkTreatments: ArtworkTreatmentSettings
  let song: RemoteSong
  let isLoading: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        ArtworkImage(
          url: session.artworkURL(id: song.albumArtworkID),
          cornerRadius: 7
        )
        .frame(width: 48, height: 48)

        VStack(alignment: .leading, spacing: 3) {
          Text(song.title)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isPlaying ? artworkTreatments.accent.color : Color.primary)
          if !subtitle.isEmpty {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 12)

        if isLoading {
          ProgressView()
            .controlSize(.small)
        }

        Text(formatDuration(song.duration ?? 0))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      .contentShape(Rectangle())
      .padding(.horizontal, 22)
      .padding(.vertical, 6)
    }
    .buttonStyle(.plain)
    .disabled(isLoading)
    .help("Play \(song.title) from \(song.albumName)")
  }

  private var isPlaying: Bool {
    player.currentEntry?.sourceID == song.id
  }

  private var subtitle: String {
    [song.artistName, song.albumName]
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
  }
}

private struct PlaylistAlbumHeader: View {
  @EnvironmentObject private var session: AppSession
  let group: PlaylistGroup
  let album: RemoteAlbum?

  var body: some View {
    TrackListAlbumLabel(
      artworkURL: session.artworkURL(id: group.songs.first?.song.albumArtworkID),
      title: group.albumTitle,
      artist: album?.artistName ?? group.artist,
      detail: group.detail(album: album)
    )
    .padding(.horizontal, 22)
    .padding(.top, 8)
  }
}

private struct LibraryLoadingView: View {
  let label: String
  @State private var showsIndicator = false

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(label)
        .foregroundStyle(.secondary)
    }
    .opacity(showsIndicator ? 1 : 0)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityHidden(!showsIndicator)
    .task {
      do {
        try await Task.sleep(for: .milliseconds(150))
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      withAnimation(.easeOut(duration: 0.08)) {
        showsIndicator = true
      }
    }
  }
}

private struct LibraryErrorView: View {
  let title: String
  let message: String
  let retry: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      Button("Try Again", action: retry)
    }
  }
}

func recentArtists(
  newestAlbums: [RemoteAlbum],
  artists: [RemoteArtist],
  limit: Int? = 20
) -> [RemoteArtist] {
  recentArtistEntries(newestAlbums: newestAlbums, artists: artists, limit: limit).map(\.artist)
}

/// Recent artists with when their newest album was added (its `created` date).
func recentArtistEntries(
  newestAlbums: [RemoteAlbum],
  artists: [RemoteArtist],
  limit: Int? = 20
) -> [(artist: RemoteArtist, added: String?)] {
  // Distinct artists can share a name (or differ only by case); keep the first match.
  let byID = Dictionary(artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
  let byName = Dictionary(
    artists.map { ($0.name.lowercased(), $0) },
    uniquingKeysWith: { first, _ in first }
  )
  var seen: Set<String> = []
  var result: [(artist: RemoteArtist, added: String?)] = []
  for album in newestAlbums {
    let artist = album.artistId.flatMap { byID[$0] } ?? byName[album.artistName.lowercased()]
    if let artist, seen.insert(artist.id).inserted {
      result.append((artist, album.created))
      if let limit, result.count == limit { break }
    }
  }
  return result
}

private func albumMetadata(_ page: AlbumPage) -> String {
  let year = page.album.releaseYear.map(String.init)
  let tracks = countLabel(page.songs.count, "track")
  let duration = formatCollectionDuration(
    page.album.duration ?? page.songs.compactMap(\.duration).reduce(0, +))
  return [year, tracks, duration.nonEmpty].compactMap { $0 }.joined(separator: " · ")
}

extension Collection {
  fileprivate subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
