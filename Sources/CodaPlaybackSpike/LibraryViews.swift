import AppKit
import SwiftUI

/// Between a page's end and the playback capsule.
let pageFootMargin: CGFloat = 16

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
      .padding(.bottom, pageFootMargin)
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

extension View {
  func artistDragSource(_ artistID: String) -> some View {
    draggable(QueueDropItem.library(.artist(artistID)))
      .dragConfiguration(.codaInternal())
  }

  func playlistDragSource(_ playlistID: String) -> some View {
    draggable(QueueDropItem.library(.playlist(playlistID)))
      .dragConfiguration(.codaInternal())
  }

  func albumDragSource(_ albumID: String) -> some View {
    draggable(QueueDropItem.library(.album(albumID)))
      .dragConfiguration(.codaInternal())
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
  let album: RemoteAlbum

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        session.noteOpenedAlbum(album)
        navigation.open(.album(album.id))
      } label: {
        VStack(alignment: .leading, spacing: 6) {
          ZStack(alignment: .topTrailing) {
            ArtworkImage(url: session.artworkURL(id: album.artworkID))
            .aspectRatio(1, contentMode: .fit)

            if let rating = session.rating(for: album) {
              RatingBadge(rating: rating, coverSize: 160)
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
        if !album.artistName.isEmpty {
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
}

private struct ArtistCard: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  let artist: RemoteArtist

  var body: some View {
    Button {
      navigation.open(.artist(artist.id))
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        ArtworkImage(
          url: session.artworkURL(id: artist.coverArt), isCircle: true)
          .aspectRatio(1, contentMode: .fit)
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
  @Environment(ThemeModel.self) private var theme
  let credit: ArtistCredit
  let openArtist: (String) -> Void
  @State private var isHovering = false

  var body: some View {
    let linkedIDs = credit.segments.compactMap(\.artistID)
    if linkedIDs.count > 1 {
      ArtistCreditView(credit: credit, openArtist: openArtist)
        .tint(isHovering ? theme.page.text : .secondary)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    } else if let artistID = linkedIDs.first {
      Button { openArtist(artistID) } label: {
        Text(credit.name)
          .foregroundStyle(isHovering ? theme.page.text : .secondary)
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

struct DiscSectionHeading: View {
  let number: Int
  let subtitle: String?
  let durationSeconds: Int
  var compact = false
  var ink = AnyShapeStyle(.secondary)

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
    .foregroundStyle(ink)
    .accessibilityElement(children: .combine)
  }
}

private struct SearchSongRow: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(ThemeModel.self) private var theme
  let song: RemoteSong
  let isLoading: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: song.albumArtworkID, purpose: .small))
        .frame(width: 48, height: 48)

        VStack(alignment: .leading, spacing: 3) {
          Text(song.title)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isPlaying ? theme.page.text : Color.primary)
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

struct LibraryLoadingView: View {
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

struct LibraryErrorView: View {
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

extension Collection {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
