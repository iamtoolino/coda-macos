import SwiftUI

/// An artist: the photo and facts at the left, all albums in one list at the right. Various Artists opens as the
/// library's compilations (REQ-LIB-3).
struct ArtistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @AppStorage("artist-page-newest-first") private var newestFirst = false
  let artistID: String

  @State private var page: ArtistPage?
  @State private var appearances: [RemoteAlbum] = []
  @State private var errorMessage: String?
  /// How far the user got in this page's unfinished albums, by album.
  @State private var progress: [String: Double] = [:]

  var body: some View {
    let page = page ?? session.cachedArtistPage(id: artistID)
    Group {
      if let page {
        let discography = Discography(
          page, appearances: appearances.isEmpty ? session.cachedAppearances(artistID: artistID) : appearances,
          newestFirst: newestFirst)
        DetailPageFrame(kind: .artist) {
          photo(page.artist, albums: discography.own)
          if !page.artist.isVariousArtists {
            FactsAndTags(
              tags: ArtistFacts.genres(discography.own),
              facts: ArtistFacts.facts(discography.own, rating: session.rating(for:)))
          }
        } header: {
          VStack(alignment: .leading, spacing: 16) {
            DetailPageTitle(text: page.artist.name, largest: 44)
            if !page.artist.isVariousArtists { primaryControls(discography.own) }
          }
        } content: {
          ArtistAlbumList(
            artistID: artistID, sections: discography.sections, progress: progress, newestFirst: $newestFirst)
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Could Not Load Artist", message: errorMessage) { Task { await load() } }
      } else {
        LibraryLoadingView(label: "Loading Artist…")
      }
    }
    .navigationTitle(page?.artist.name ?? "Artist")
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction(perform: refresh))
    .task { await load() }
    .task(id: unfinished) { await readProgress() }
  }

  private func photo(_ artist: RemoteArtist, albums: [RemoteAlbum]) -> some View {
    ArtworkImage(
      url: session.artworkURL(id: artist.coverArt, purpose: .hero),
      interimURL: session.artworkURL(id: artist.coverArt), missingSymbol: "person.fill")
      .aspectRatio(1, contentMode: .fit)
      .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
      .artistDragSource(artistID)
      .contextMenu {
        Button("Play", systemImage: "play") { session.perform(.play, albums: albums, in: player) }
        ArtistPlayItems(albums: albums)
      }
      .accessibilityElement()
      .accessibilityLabel(artist.name)
      .accessibilityAddTraits(.isImage)
  }

  private func primaryControls(_ albums: [RemoteAlbum]) -> some View {
    let isCurrent = player.currentEntry?.albumID.map { id in albums.contains { $0.id == id } } ?? false
    let action = AlbumPrimaryAction(isCurrent: isCurrent, isPlaying: player.isPlaying, resumePoint: nil)
    let play = { session.perform(.play, albums: albums, in: player) }
    return PlayMenuButton(
      title: action.title, symbol: action.symbol,
      help: isCurrent ? "\(action.title) the artist's album" : "Play the artist's albums"
    ) {
      switch action {
      case .play, .resume: play()
      case .continueQueue: player.play()
      case .pause: player.pause()
      }
    } menu: {
      if isCurrent { Button("Play from Start", systemImage: "backward.end", action: play) }
      ArtistPlayItems(albums: albums)
    }
    .disabled(albums.isEmpty)
  }

  // MARK: Loading

  private func refresh() {
    let photo = page?.artist.coverArt
    session.forgetArtistPage(id: artistID)
    Task {
      await session.refreshArtwork(id: photo)
      await load()
    }
  }

  private func load() async {
    errorMessage = nil
    do {
      guard let loaded = try await session.readArtistPage(id: artistID) else { return }
      if page != loaded { page = loaded }
      let found = await session.appearances(of: loaded)
      if !Task.isCancelled, appearances != found { appearances = found }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private var unfinished: [AlbumResumeItem] {
    let albums = Set((page?.albums ?? []).map(\.id) + appearances.map(\.id))
    return albumResume.items.filter { albums.contains($0.album.id) }
  }

  /// A saved place names a song; how far it is takes the album's songs.
  private func readProgress() async {
    var progress: [String: Double] = [:]
    for item in unfinished {
      guard let page = await session.albumPage(id: item.album.id) else { continue }
      progress[item.album.id] = AlbumResumePoint(item, in: page)?.progress
    }
    if !Task.isCancelled, progress != self.progress { self.progress = progress }
  }
}

/// An artist's ways to play besides Play (BP-UI-5).
private struct ArtistPlayItems: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let albums: [RemoteAlbum]

  var body: some View {
    Group {
      if albums.count > 1 {
        Button("Play Newest", systemImage: "sparkles") { perform(.play, albums.byReleaseDate(newestFirst: true)) }
        Button("Play Best Rated", systemImage: "star") { perform(.play, bestRated) }
          .disabled(bestRated.isEmpty)
      }
      Button("Shuffle", systemImage: "shuffle") { perform(.shuffle, albums) }
      Divider()
      QueueAddItems(playNext: { perform(.playNext, albums) }, addToQueue: { perform(.addToQueue, albums) })
    }
    .disabled(albums.isEmpty)
  }

  private var bestRated: [RemoteAlbum] { ArtistFacts.bestRated(albums, rating: session.rating(for:)) }

  private func perform(_ action: QueueAction, _ albums: [RemoteAlbum]) {
    session.perform(action, albums: albums, in: player)
  }
}

// MARK: Albums

private struct ArtistAlbumList: View {
  let artistID: String
  let sections: [Discography.Section]
  let progress: [String: Double]
  @Binding var newestFirst: Bool

  var body: some View {
    List {
      ForEach(sections) { section in
        let isFirst = section.id == sections.first?.id
        heading(section, isFirst: isFirst)
        ForEach(section.albums) { album in
          ArtistAlbumRow(
            album: album, pageArtistID: artistID, namesArtist: section.kind == .appearsOn, progress: progress[album.id])
            .listRowInsets(EdgeInsets())
        }
      }
    }
    .detailPageList(rowHeight: 24)
    .passesSpaceToPlayback()
  }

  private func heading(_ section: Discography.Section, isFirst: Bool) -> some View {
    HStack(spacing: 6) {
      CapsHeading(section.kind.title).foregroundStyle(CodaInk.secondary)
      Text("\(section.albums.count)")
        .font(.system(size: 11, weight: .semibold).monospacedDigit())
        .foregroundStyle(CodaInk.quaternary)
      if isFirst {
        let order = newestFirst ? "Newest First" : "Oldest First"
        Button {
          newestFirst.toggle()
        } label: {
          Image(systemName: newestFirst ? "arrow.up" : "arrow.down")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(CodaInk.secondary)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(false)
        .help(order)
        .accessibilityLabel("Order")
        .accessibilityValue(order)
      }
    }
    .frame(height: 24)
    .padding(.top, isFirst ? 0 : 18)
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isHeader)
    .listRowInsets(EdgeInsets())
  }
}

private struct ArtistAlbumRow: View {
  private static let coverSize: CGFloat = 64
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  let album: RemoteAlbum
  let pageArtistID: String
  let namesArtist: Bool
  let progress: Double?
  @State private var isHovered = false

  var body: some View {
    let isCurrent = player.currentEntry?.albumID == album.id
    let chip: CoverChip? = isCurrent ? .playing(player.isPlaying) : progress.map(CoverChip.unfinished)
    Button(action: open) {
      HStack(spacing: 14) {
        Text(album.releaseYear.map(String.init) ?? "–")
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .foregroundStyle(theme.page.text)
          .frame(width: 36, alignment: .leading)
        ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: .small))
          .frame(width: Self.coverSize, height: Self.coverSize)
          .coverMarks(size: Self.coverSize, rating: session.rating(for: album), chip: isHovered ? nil : chip)
        VStack(alignment: .leading, spacing: 2) {
          Text(album.name)
            .font(.system(size: 15))
            .foregroundStyle(isCurrent ? theme.page.text : CodaInk.primary)
          Text(detail(spoken: false))
            .font(.system(size: 12))
            .foregroundStyle(CodaInk.secondary)
        }
        .lineLimit(1)
        Spacer(minLength: 0)
      }
      .fadesWithTheme(theme.page)
      .frame(height: 72)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel([album.name, album.releaseYear.map(String.init), detail(spoken: true)].compactMap { $0 }.joined(separator: ", "))
    .accessibilityValue(
      [chip?.accessibilityValue, session.rating(for: album).map { "Rated \($0)" }].compactMap { $0 }
        .joined(separator: ", "))
    .accessibilityAction(named: "Play", play)
    .overlay(alignment: .bottomLeading) {
      if isHovered {
        CoverPlayButton(coverSize: Self.coverSize, help: saved == nil ? "Play \(album.name)" : "Resume \(album.name)", action: play)
          .padding(.leading, 36 + 14)
          .padding(.bottom, (72 - Self.coverSize) / 2)
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .contextMenu { AlbumContextMenu(album: album, pageArtistID: pageArtistID) }
    .albumDragSource(album.id)
  }

  private var saved: AlbumResumeItem? {
    player.currentEntry?.albumID == album.id ? nil : albumResume.items.first { $0.album.id == album.id }
  }

  private func detail(spoken: Bool) -> String {
    let seconds = album.duration ?? 0
    return [
      namesArtist ? album.artistName : "",
      spoken ? spokenCollectionDuration(seconds) : formatCollectionDuration(seconds),
    ].compactMap(\.nonEmpty).joined(separator: " · ")
  }

  private func open() {
    session.noteOpenedAlbum(album)
    navigation.open(.album(album.id))
  }

  private func play() {
    if let saved {
      session.resume(saved, with: player)
    } else {
      session.perform(.play, albums: [album], in: player)
    }
  }
}
