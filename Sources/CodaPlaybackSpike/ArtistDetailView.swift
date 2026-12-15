import SwiftUI

/// An artist: the photo and facts at the left, all albums in one list at the right. Various Artists opens as the
/// library's compilations (REQ-LIB-3).
struct ArtistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @AppStorage(Discography.newestFirstKey) private var newestFirst = false
  let artistID: String

  @State private var page: ArtistPage?
  @State private var appearances: [RemoteAlbum] = []
  @State private var errorMessage: String?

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
            artistID: artistID, sections: discography.sections, newestFirst: $newestFirst)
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
  }

  @ViewBuilder
  private func photo(_ artist: RemoteArtist, albums: [RemoteAlbum]) -> some View {
    let picture = ArtworkImage(
      url: session.artworkURL(id: artist.coverArt, purpose: .hero),
      interimURL: session.artworkURL(id: artist.coverArt),
      missingSymbol: artist.isVariousArtists ? "square.stack" : "person.fill")
      .aspectRatio(1, contentMode: .fit)
      .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
      .accessibilityElement()
      .accessibilityLabel(artist.name)
      .accessibilityAddTraits(.isImage)
    // Nobody plays all of the library's compilations at once.
    if artist.isVariousArtists {
      picture
    } else {
      picture
        .artistDragSource(artistID)
        .contextMenu {
          Button("Play", systemImage: "play") { session.perform(.play, albums: albums, in: player) }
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
    do {
      guard let loaded = try await session.readArtistPage(id: artistID) else { return }
      if page != loaded { page = loaded }
      let found = await session.appearances(of: loaded)
      if !Task.isCancelled, appearances != found { appearances = found }
    } catch {
      errorMessage = error.localizedDescription
    }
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

  var body: some View {
    let isCurrent = player.currentEntry?.albumID == album.id
    let chip: CoverChip? = isCurrent ? .playing(player.isPlaying) : unfinished.map { .unfinished($0.point.progress) }
    Button(action: open) {
      HStack(spacing: Self.spacing) {
        Text(album.releaseYear.map(String.init) ?? "–")
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .foregroundStyle(theme.page.text)
          .frame(width: Self.yearWidth, alignment: .leading)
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
      .frame(height: Self.height)
      .contentShape(Rectangle())
      // On the label: around the button, a list gives the drag to the button.
      .albumDragSource(album.id)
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
        CoverPlayButton(coverSize: Self.coverSize, help: unfinished == nil ? "Play \(album.name)" : "Resume \(album.name)", action: play)
          .padding(.leading, Self.yearWidth + Self.spacing)
          .padding(.bottom, (Self.height - Self.coverSize) / 2)
          .accessibilityHidden(true)
      }
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
    .contextMenu { AlbumContextMenu(album: album, pageArtistID: pageArtistID) }
  }

  private var unfinished: AlbumResumeCoordinator.Place? {
    player.currentEntry?.albumID == album.id ? nil : albumResume.places[album.id]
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
    if let unfinished {
      session.resume(unfinished.item, with: player)
    } else {
      session.perform(.play, albums: [album], in: player)
    }
  }
}
