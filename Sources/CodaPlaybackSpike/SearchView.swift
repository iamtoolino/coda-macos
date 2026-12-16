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
    .refreshes(page: .search) { reloads += 1 }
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
      title: SearchKind.artists.title, count: results.artists.count, pageSize: columns,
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
      SectionHeader(title: SearchKind.albums.title, showAll: showAll(.albums, query, if: results.albums.count > shown))
      LazyVGrid(columns: ListColumns.columns(columns, gap: gap), alignment: .leading, spacing: 4) {
        ForEach(results.albums.prefix(shown)) { album in
          AlbumRow(album: album, isMatch: SearchFacts.isExact(album.name, query))
        }
      }
    }
  }

  private func songs(_ query: String) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      SectionHeader(title: SearchKind.songs.title, showAll: showAll(.songs, query, if: results.songs.count >= Self.songLimit))
      LazyVStack(spacing: 0) {
        ForEach(results.songs) { song in
          SongResultRow(song: song, isMatch: SearchFacts.isExact(song.title, query))
        }
      }
    }
  }

  private func showAll(_ kind: SearchKind, _ query: String, if hasMore: Bool) -> (() -> Void)? {
    // The server, which lists them all, finds nothing for a single letter.
    hasMore && !SearchFacts.isTooShortForServer(query) ? { navigation.open(.searchResults(kind, query)) } : nil
  }

  private func openTopResult() {
    opensTopResult = false
    if let route = SearchFacts.topResult(results, query: answered ?? "") { navigation.open(route) }
  }

  /// The Artists page's list, when it was read already.
  private func artists(_ request: SessionRequestContext) async throws -> [RemoteArtist] {
    if let all = session.artistLists.all { return all.flatMap(\.items) }
    return try await request.client.artists()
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
            artists: SearchFacts.artists(
              try await artists(request), withLetter: text, limit: Self.artistLimit), albums: [], songs: [])
        } else {
          try await request.client.search(
            text, artistCount: Self.artistLimit, albumCount: Self.albumLimit, songCount: Self.songLimit)
        }
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      // The page has arrived before its first results, so they fade in; later ones replace them at once (BP-UI-2).
      withAnimation(answered == nil && !opensTopResult ? Motion.sectionFade.animation : nil) {
        (results, errorMessage, answered) = (found, nil, text)
      }
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      (results, errorMessage, answered) = (.empty, error.localizedDescription, text)
    }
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
          CountedHeading(title: "\(kind.title) for “\(query)”")
          list(width: width)
          if let errorMessage {
            HStack(spacing: 12) {
              Text(errorMessage)
                .foregroundStyle(CodaInk.secondary)
              Button("Try Again") { self.errorMessage = nil }
            }
            .frame(maxWidth: .infinity)
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Couldn't Search", message: errorMessage) { reloads += 1 }
      } else if hasMore {
        LibraryLoadingView(label: "Searching…")
      } else {
        ContentUnavailableView.search(text: query)
      }
    }
    .navigationTitle("\(kind.title): \(query)")
    .refreshes(page: .searchResults(kind, query)) { Task { await load(after: .empty) } }
    .task(id: reloads) { if results.isEmpty { await load(after: results) } }
  }

  @ViewBuilder
  private func list(width: CGFloat) -> some View {
    let gap: CGFloat = 24
    let columns = ListColumns.columns(ListColumns.count(width: width, gap: gap), gap: gap)
    switch kind {
    case .artists:
      LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
        ForEach(results.artists) { ArtistRow(artist: $0, isPlaying: nil) }
        nextPage
      }
    case .albums:
      LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
        ForEach(results.albums) { AlbumRow(album: $0, isMatch: SearchFacts.isExact($0.name, query)) }
        nextPage
      }
    case .songs:
      LazyVStack(spacing: 0) {
        ForEach(results.songs) { SongResultRow(song: $0, isMatch: SearchFacts.isExact($0.title, query)) }
        nextPage
      }
    }
  }

  /// The lazy list's last place, so it appears, and reads, only when the end is near.
  @ViewBuilder
  private var nextPage: some View {
    if hasMore, errorMessage == nil {
      ProgressView()
        .controlSize(.small)
        .frame(maxWidth: .infinity, minHeight: 60)
        .task(id: results.count) { await load(after: results) }
    }
  }

  /// The page after `known`; after none, it takes the place of what is shown.
  private func load(after known: LibrarySearchResults) async {
    guard let request = session.sessionRequestContext() else { return }
    errorMessage = nil
    func count(_ other: SearchKind) -> Int { kind == other ? Self.pageSize : 0 }
    do {
      let page = try await request.client.search(
        query, artistCount: count(.artists), albumCount: count(.albums), songCount: count(.songs),
        artistOffset: known.artists.count, albumOffset: known.albums.count, songOffset: known.songs.count)
      // A refresh in the meantime has another end to go on from.
      guard !Task.isCancelled, session.isCurrent(request), known.isEmpty || known.count == results.count else { return }
      let longer = known.adding(page)
      hasMore = page.count == Self.pageSize && longer.count > known.count
      withAnimation(results.isEmpty ? Motion.sectionFade.animation : nil) { results = longer }
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      errorMessage = error.localizedDescription
    }
  }
}

extension LibrarySearchResults {
  var count: Int { artists.count + albums.count + songs.count }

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
  @State private var showsPlay = false

  var body: some View {
    let isPlaying = player.currentEntry?.albumID == album.id ? player.isPlaying : nil
    Button {
      session.open(album, in: navigation)
    } label: {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: .small), size: Self.coverSize)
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
    .accessibilityValue(rowAccessibilityValue(isPlaying: isPlaying, isMatch: isMatch))
    .accessibilityAction(named: "Play", play)
    .overlay(alignment: .leading) {
      if showsPlay {
        SmallCoverPlayButton(coverSize: Self.coverSize, help: "Play \(album.name)", action: play)
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .onPointerRest { showsPlay = $0 }
    .contextMenu { AlbumContextMenu(album: album) }
    .albumDragSource(album.id)
  }

  private func play() { session.perform(.play, albums: [album], in: player) }
}

/// A double-click, Return or ▶ plays the album from the song. Not a system list, which can't stand in a page that
/// scrolls as one with other sections.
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
    .focusable(interactions: .activate)
    .focusEffectDisabled(false)
    .onKeyPress(.return) {
      play()
      return .handled
    }
    .accessibilityAddTraits(.isButton)
    .accessibilityAction(.default, play)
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
