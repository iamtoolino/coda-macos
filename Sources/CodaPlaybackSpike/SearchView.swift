import SwiftUI

/// The results for the toolbar's search field, as they are typed.
struct SearchView: View {
  private static let artistLimit = 24
  private static let albumLimit = 24
  private static let songLimit = 40

  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(LibrarySearch.self) private var search

  @State private var results = LibrarySearchResults.empty
  /// The text `results` or `errorMessage` answers.
  @State private var answered: String?
  @State private var errorMessage: String?
  @State private var reloads = 0
  /// Return came before the answer.
  @State private var opensTopResult = false

  private struct Read: Equatable {
    let text: String
    let reloads: Int
  }

  var body: some View {
    let query = answered ?? ""
    Group {
      if let errorMessage {
        LibraryErrorView(title: "Couldn't Search", message: errorMessage) { reloads += 1 }
      } else if answered == nil {
        LibraryLoadingView(label: "Searching…")
      } else if results.isEmpty {
        ContentUnavailableView.search(text: query)
      } else {
        LibraryPage(spacing: 32) { width in
          if !results.artists.isEmpty { artists(query, width: width) }
          if !results.albums.isEmpty { albums(query, width: width) }
          if !results.songs.isEmpty { songs(query) }
        }
        // Another search starts at the top, on each shelf's first page.
        .id(query)
      }
    }
    .navigationTitle("Search")
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction { reloads += 1 })
    .task(id: Read(text: search.text, reloads: reloads)) { await load() }
    .onChange(of: search.submits) {
      guard navigation.path.last == .search else { return }
      if answered == search.text { openTopResult() } else { opensTopResult = true }
    }
  }

  private func artists(_ query: String, width: CGFloat) -> some View {
    let size: CGFloat = 88, gap: CGFloat = 24
    let columns = max(1, Int((width + gap) / (size + gap)))
    return PagedSection(
      title: "Artists", count: results.artists.count, pageSize: columns,
      showAll: showAll(.artists, query, if: results.artists.count > columns)
    ) { range in
      HStack(alignment: .top, spacing: gap) {
        ForEach(results.artists[range]) { artist in
          ArtistCircle(artist: artist, size: size, isMatch: SearchFacts.isExact(artist.name, query))
        }
      }
    }
  }

  private func albums(_ query: String, width: CGFloat) -> some View {
    let gap: CGFloat = 24
    let columns = ListColumns.count(width: width, gap: gap)
    let shown = columns * 3
    return VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: "Albums", showAll: showAll(.albums, query, if: results.albums.count > shown))
      LazyVGrid(columns: ListColumns.columns(columns, gap: gap), alignment: .leading, spacing: 4) {
        ForEach(results.albums.prefix(shown)) { album in
          AlbumRow(album: album, isMatch: SearchFacts.isExact(album.name, query))
        }
      }
    }
  }

  private func songs(_ query: String) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: "Songs", showAll: showAll(.songs, query, if: results.songs.count >= Self.songLimit))
      LazyVStack(spacing: 0) {
        ForEach(results.songs) { song in
          SongResultRow(song: song, isMatch: SearchFacts.isExact(song.title, query))
        }
      }
    }
  }

  private func showAll(_ kind: SearchKind, _ query: String, if hasMore: Bool) -> (() -> Void)? {
    hasMore ? { navigation.open(.searchResults(kind, query)) } : nil
  }

  private func openTopResult() {
    opensTopResult = false
    if let route = SearchFacts.topResult(results, query: search.text) { navigation.open(route) }
  }

  private func load() async {
    let text = search.text
    // Clearing the field takes this page away.
    guard !text.isEmpty else { return }
    if answered != text {
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled else { return }
    }
    guard let request = session.sessionRequestContext() else { return }
    do {
      let found =
        if SearchFacts.isTooShortForServer(text) {
          LibrarySearchResults(
            artists: SearchFacts.artists(try await request.client.artists(), withLetter: text), albums: [], songs: [])
        } else {
          try await request.client.search(
            text, artistCount: Self.artistLimit, albumCount: Self.albumLimit, songCount: Self.songLimit)
        }
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      (results, errorMessage) = (found, nil)
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      (results, errorMessage) = (.empty, error.localizedDescription)
    }
    answered = text
    if opensTopResult, navigation.path.last == .search { openTopResult() }
    opensTopResult = false
  }
}

/// Every result of one kind.
struct SearchResultsView: View {
  private static let pageSize = 100

  @EnvironmentObject private var session: AppSession
  let kind: SearchKind
  let query: String

  @State private var results = LibrarySearchResults.empty
  @State private var hasMore = true
  @State private var errorMessage: String?
  @State private var reloads = 0

  var body: some View {
    Group {
      if !results.isEmpty {
        LibraryPage(spacing: 12) { width in
          CountedHeading(title: "\(title) for “\(query)”")
          list(width: width)
          if hasMore {
            // Another page as soon as the end is near.
            ProgressView()
              .controlSize(.small)
              .frame(maxWidth: .infinity)
              .task(id: results) { await loadMore() }
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Couldn't Search", message: errorMessage) { reloads += 1 }
      } else {
        LibraryLoadingView(label: "Searching…")
      }
    }
    .navigationTitle("\(title): \(query)")
    .task(id: reloads) { if results.isEmpty { await loadMore() } }
  }

  private var title: String {
    switch kind {
    case .artists: "Artists"
    case .albums: "Albums"
    case .songs: "Songs"
    }
  }

  @ViewBuilder
  private func list(width: CGFloat) -> some View {
    let gap: CGFloat = 24
    let columns = ListColumns.columns(ListColumns.count(width: width, gap: gap), gap: gap)
    switch kind {
    case .artists:
      LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
        ForEach(results.artists) { ArtistRow(artist: $0, isPlaying: nil) }
      }
    case .albums:
      LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
        ForEach(results.albums) { AlbumRow(album: $0, isMatch: SearchFacts.isExact($0.name, query)) }
      }
    case .songs:
      LazyVStack(spacing: 0) {
        ForEach(results.songs) { SongResultRow(song: $0, isMatch: SearchFacts.isExact($0.title, query)) }
      }
    }
  }

  private func loadMore() async {
    guard let request = session.sessionRequestContext() else { return }
    errorMessage = nil
    func count(_ other: SearchKind) -> Int { kind == other ? Self.pageSize : 0 }
    do {
      let page = try await request.client.search(
        query, artistCount: count(.artists), albumCount: count(.albums), songCount: count(.songs),
        artistOffset: results.artists.count, albumOffset: results.albums.count, songOffset: results.songs.count)
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      let longer = results.adding(page)
      // A page without anything new is the end.
      hasMore = longer != results
      results = longer
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      hasMore = false
      errorMessage = error.localizedDescription
    }
  }
}

extension LibrarySearchResults {
  /// The next page's results added, none twice.
  func adding(_ page: LibrarySearchResults) -> LibrarySearchResults {
    func joined<Item: Identifiable>(_ items: [Item], _ more: [Item]) -> [Item] where Item.ID == String {
      let known = Set(items.map(\.id))
      return items + more.filter { !known.contains($0.id) }
    }
    return LibrarySearchResults(
      artists: joined(artists, page.artists), albums: joined(albums, page.albums), songs: joined(songs, page.songs))
  }
}

// MARK: Rows

private struct AlbumRow: View {
  private static let coverSize: CGFloat = 52
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  let album: RemoteAlbum
  let isMatch: Bool
  @State private var isHovered = false

  var body: some View {
    let isPlaying = player.currentEntry?.albumID == album.id ? player.isPlaying : nil
    Button {
      session.open(album, in: navigation)
    } label: {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: .small))
          .frame(width: Self.coverSize, height: Self.coverSize)
        VStack(alignment: .leading, spacing: 2) {
          PlayingTitle(
            title: album.name, isPlaying: isPlaying, size: 15,
            ink: isMatch || isPlaying != nil ? theme.page.text : CodaInk.primary)
          Text(AlbumFacts.artistAndYear(album))
            .font(.system(size: 12))
            .foregroundStyle(CodaInk.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .fadesWithTheme(theme.page)
      .frame(height: 60)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel([album.name, AlbumFacts.artistAndYear(album)].compactMap(\.nonEmpty).joined(separator: ", "))
    .accessibilityValue(isPlaying.map { CoverChip.playing($0).accessibilityValue } ?? "")
    .accessibilityAction(named: "Play", play)
    .overlay(alignment: .leading) {
      if isHovered {
        SmallCoverPlayButton(coverSize: Self.coverSize, help: "Play \(album.name)", action: play)
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .contextMenu { AlbumContextMenu(album: album) }
    .albumDragSource(album.id)
  }

  private func play() { session.perform(.play, albums: [album], in: player) }
}

/// A double-click or ▶ plays the album from the song.
private struct SongResultRow: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let song: RemoteSong
  let isMatch: Bool
  @State private var isHovered = false

  var body: some View {
    SongRow(
      song: song, coverURL: session.artworkURL(id: song.albumArtworkID, purpose: .small), height: 40, coverSize: 30,
      isMatch: isMatch, isPlaying: player.currentEntry?.sourceID == song.id ? player.isPlaying : nil, play: play
    )
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .onTapGesture(count: 2, perform: play)
    .accessibilityAction(named: "Play", play)
    .contextMenu {
      SongMenuItems(songs: [song], showsAlbum: true, play: play) {
        session.playNext(songs: [song], in: player)
      } addToQueue: {
        session.append(songs: [song], to: player)
      }
    }
    .draggable(QueueDropItem.library(.song(song.id)))
    .dragConfiguration(.codaInternal())
  }

  private func play() { session.playAlbum(from: song, in: player) }
}
