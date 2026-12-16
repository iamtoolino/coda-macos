import SwiftUI

/// An artist: the photo and facts at the left, all albums in one list at the right. Various Artists opens as the
/// library's compilations (REQ-LIB-3).
struct ArtistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(ThemeModel.self) private var theme
  @AppStorage(Discography.newestFirstKey) private var newestFirst = false
  let artistID: String

  @State private var page: ArtistPage?
  @State private var appearances: [RemoteAlbum] = []
  @State private var errorMessage: String?

  var body: some View {
    // In memory, the page is there in its first frame; else what the list that opened it knew.
    let page = page ?? session.cachedArtistPage(id: artistID)
    let artist = page?.artist ?? session.openedArtist(id: artistID)
    Group {
      if let artist {
        let discography = Discography(
          page ?? ArtistPage(artist: artist, albums: []),
          appearances: appearances.isEmpty ? session.cachedAppearances(artistID: artistID) : appearances,
          newestFirst: newestFirst)
        DetailPageFrame(kind: .artist) { size in
          photo(artist, albums: discography.own, size: size)
          if !artist.isVariousArtists {
            FactsAndTags(
              tags: ArtistFacts.genres(discography.own),
              facts: ArtistFacts.facts(discography.own, rating: session.rating(for:)))
          }
        } header: {
          VStack(alignment: .leading, spacing: 16) {
            DetailPageTitle(text: artist.name, largest: 44)
            if !artist.isVariousArtists { primaryControls(discography.own) }
          }
        } content: {
          if page == nil {
            placeholder
          } else {
            ArtistAlbumList(
              artistID: artistID, sections: discography.sections, newestFirst: $newestFirst)
          }
        }
      } else {
        placeholder
      }
    }
    .navigationTitle(artist?.name ?? "Artist")
    .refreshes(page: .artist(artistID), refresh)
    .task { await load() }
  }

  private var placeholder: some View {
    PagePlaceholder(name: "Artist", errorMessage: errorMessage) { Task { await load() } }
  }

  @ViewBuilder
  private func photo(_ artist: RemoteArtist, albums: [RemoteAlbum], size: CGFloat) -> some View {
    let picture = DetailPageCover(
      artworkID: artist.coverArt, name: artist.name, size: size,
      missingSymbol: artist.isVariousArtists ? "square.stack" : "person.fill")
    // Nobody plays all of the library's compilations at once.
    if artist.isVariousArtists {
      picture
    } else {
      picture
        .artistDragSource(artistID)
        .contextMenu {
          Button("Play", systemImage: "play") { session.perform(.play, albums: albums, in: player) }
            .disabled(albums.isEmpty)
          ArtistPlayItems(albums: albums)
        }
    }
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
    // The colours wait for the picture, the page doesn't wait for them.
    async let knownTheme: Void = showTheme(of: session.openedArtist(id: artistID))
    do {
      guard let loaded = try await session.readArtistPage(id: artistID) else { return }
      if page != loaded { page = loaded }
      async let appearances: Void = readAppearances(of: loaded)
      // One after the other: the last cover asked for gives the colours.
      await knownTheme
      await showTheme(of: loaded.artist)
      await appearances
    } catch {
      errorMessage = error.localizedDescription
    }
    await knownTheme
  }

  private func readAppearances(of page: ArtistPage) async {
    let found = await session.appearances(of: page)
    if !Task.isCancelled, appearances != found { appearances = found }
  }

  private func showTheme(of artist: RemoteArtist?) async {
    guard let artist else { return }
    await theme.showPage(.artist(artistID), cover: session.cover(id: artist.coverArt))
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
  @Binding var newestFirst: Bool

  var body: some View {
    List {
      ForEach(sections) { section in
        let isFirst = section.id == sections.first?.id
        heading(section, isFirst: isFirst)
        ForEach(section.albums) { album in
          ArtistAlbumRow(
            album: album, pageArtistID: artistID, namesArtist: section.kind == .appearsOn)
            .listRowInsets(EdgeInsets())
        }
      }
    }
    .detailPageList(rowHeight: 24)
    .passesSpaceToPlayback()
  }

  private func heading(_ section: Discography.Section, isFirst: Bool) -> some View {
    HStack(spacing: 6) {
      CountedHeading(title: section.kind.title, count: section.albums.count)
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
        .accessibilityLabel(order)
      }
    }
    .frame(height: 24)
    .padding(.top, isFirst ? 0 : 18)
    .listRowInsets(EdgeInsets())
  }
}

private struct ArtistAlbumRow: View {
  private static let height: CGFloat = 72
  private static let coverSize: CGFloat = 64
  private static let yearWidth: CGFloat = 36
  private static let spacing: CGFloat = 14
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(ThemeModel.self) private var theme
  let album: RemoteAlbum
  let pageArtistID: String
  let namesArtist: Bool
  @State private var isHovered = false
  @State private var showsPlay = false

  var body: some View {
    let isCurrent = player.currentEntry?.albumID == album.id
    let chip: CoverChip? = isCurrent ? .playing(player.isPlaying) : albumResume.places[album.id].map { .unfinished($0.point.progress) }
    Button(action: open) {
      HStack(spacing: Self.spacing) {
        Text(album.releaseYear.map(String.init) ?? "–")
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .foregroundStyle(theme.page.text)
          .frame(width: Self.yearWidth, alignment: .leading)
        ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: .small), size: Self.coverSize)
          .coverMarks(size: Self.coverSize, rating: session.rating(for: album), chip: showsPlay ? nil : chip)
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
      .frame(height: Self.height)
      .contentShape(Rectangle())
      // On the label: around the button, a list gives the drag to the button.
      .albumDragSource(album.id)
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel([album.name, album.releaseYear.map(String.init), detail(spoken: true)].compactMap { $0 }.joined(separator: ", "))
    .accessibilityValue(spokenMarks(rating: session.rating(for: album), chip: chip))
    .accessibilityAction(named: "Play", play)
    .overlay(alignment: .bottomLeading) {
      CoverPlayButton(
        isShown: showsPlay, coverSize: Self.coverSize, help: unfinished == nil ? "Play \(album.name)" : "Resume \(album.name)", action: play
      )
      .padding(.leading, Self.yearWidth + Self.spacing)
      .padding(.bottom, (Self.height - Self.coverSize) / 2)
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .onPointerRest { showsPlay = $0 }
    .contextMenu { AlbumContextMenu(album: album, pageArtistID: pageArtistID) }
  }

  private var unfinished: AlbumResumeItem? {
    player.currentEntry?.albumID == album.id ? nil : albumResume.item(ofAlbum: album.id)
  }

  private func detail(spoken: Bool) -> String {
    let seconds = album.duration ?? 0
    return [
      namesArtist ? album.artistName : "",
      spoken ? spokenCollectionDuration(seconds) : formatCollectionDuration(seconds),
    ].compactMap(\.nonEmpty).joined(separator: " · ")
  }

  private func open() {
    session.open(album, in: navigation)
  }

  private func play() { session.play(album, unfinished: unfinished, in: player) }
}
