import SwiftUI

/// A playlist: the server's picture at the left, every song a row of its own at the right (REQ-QUEUE-2).
struct PlaylistDetailView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let playlistID: String

  @State private var playlist: RemotePlaylist?
  @State private var errorMessage: String?

  var body: some View {
    let playlist = playlist ?? session.cachedPlaylist(id: playlistID)
    Group {
      if let playlist {
        DetailPageFrame(kind: .playlist) {
          picture(playlist)
          if let madeBy = PlaylistFacts.madeBy(playlist) {
            Text(madeBy)
              .font(.system(size: 12))
              .foregroundStyle(CodaInk.secondary)
              .lineLimit(2)
          }
        } header: {
          PlaylistHeader(playlist: playlist) { perform($0, playlist) }
        } content: {
          if playlist.songs.isEmpty {
            ContentUnavailableView(
              "No Songs", systemImage: "music.note.list", description: Text("Save a queue as a playlist to fill it."))
          } else {
            PlaylistSongList(songs: playlist.songs)
          }
        }
      } else if let errorMessage {
        LibraryErrorView(title: "Could Not Load Playlist", message: errorMessage) { Task { await load() } }
      } else {
        LibraryLoadingView(label: "Loading Playlist…")
      }
    }
    .navigationTitle(playlist?.name ?? "Playlist")
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction(perform: refresh))
    .task(id: session.savedPlaylistCount) { await load() }
  }

  private func picture(_ playlist: RemotePlaylist) -> some View {
    ArtworkImage(
      url: session.artworkURL(id: playlist.coverArt, purpose: .hero),
      interimURL: session.artworkURL(id: playlist.coverArt))
      .aspectRatio(1, contentMode: .fit)
      .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
      .draggable(QueueDropItem.library(.playlist(playlist.id)))
      .dragConfiguration(.codaInternal())
      .contextMenu {
        Button("Play", systemImage: "play") { perform(.play, playlist) }
        QueueAddItems(playNext: { perform(.playNext, playlist) }, addToQueue: { perform(.addToQueue, playlist) })
      }
      .accessibilityElement()
      .accessibilityLabel(playlist.name)
      .accessibilityAddTraits(.isImage)
  }

  private func perform(_ action: QueueAction, _ playlist: RemotePlaylist) {
    session.perform(action, songs: playlist.songs, in: player)
  }

  private func refresh() {
    Task {
      await session.refreshArtwork(id: playlist?.coverArt)
      await load()
    }
  }

  private func load() async {
    errorMessage = nil
    do {
      guard let loaded = try await session.readPlaylist(id: playlistID) else { return }
      if playlist != loaded { playlist = loaded }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

private struct PlaylistHeader: View {
  @Environment(ThemeModel.self) private var theme
  let playlist: RemotePlaylist
  let perform: (QueueAction) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      CapsHeading("Playlist")
        .foregroundStyle(theme.page.text)
        .fadesWithTheme(theme.page)
      Text(playlist.name)
        .font(.system(size: 30, weight: .bold))
        .tracking(-0.45)
        .foregroundStyle(CodaInk.primary)
        .lineLimit(3)
        .accessibilityAddTraits(.isHeader)
        .padding(.top, 4)
      Text(PlaylistFacts.headerLine(playlist))
        .accessibilityLabel(PlaylistFacts.headerLine(playlist, spoken: true))
        .font(.system(size: 13))
        .foregroundStyle(CodaInk.secondary)
        .lineLimit(1)
        .padding(.top, 6)
      PlayMenuButton(title: "Play", symbol: "play.fill", help: "Play the playlist") {
        perform(.play)
      } menu: {
        Button("Shuffle", systemImage: "shuffle") { perform(.shuffle) }
        QueueAddItems(playNext: { perform(.playNext) }, addToQueue: { perform(.addToQueue) })
      }
      .disabled(playlist.songs.isEmpty)
      .padding(.top, 16)
    }
  }
}

// MARK: Songs

/// Rows go by their place: a playlist may hold a song twice.
private struct PlaylistSongList: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let songs: [RemoteSong]
  @State private var selection: Set<Int> = []
  @State private var pointer = RowPointer<Int>()

  var body: some View {
    let current = playlistPlayingIndex(songs, queue: player.queue, currentIndex: player.currentIndex)
    List(songs.indices, id: \.self, selection: $selection) { index in
      let song = songs[index]
      PlaylistSongRow(
        song: song, coverURL: session.artworkURL(id: song.albumArtworkID, purpose: .small),
        isSelected: selection.contains(index), isPlaying: index == current ? player.isPlaying : nil
      ) {
        selection = [index]
        play(from: index)
      }
      .notesPointer(pointer, index)
      .accessibilityAction(named: "Play") { play(from: index) }
      // The list drags every selected row, so each carries only itself and its place.
      .draggable(QueueDropItem.library(.song(song.id, listIndex: index)))
      .dragConfiguration(.codaInternal())
      .listRowInsets(EdgeInsets())
    }
    .detailPageList(rowHeight: PlaylistSongRow.height)
    .contextMenu(forSelectionType: Int.self) { indices in
      let chosen = indices.sorted().compactMap { songs[safe: $0] }
      SongMenuItems(songs: chosen, showsAlbum: true) {
        if let first = indices.min() { play(from: first) }
      } playNext: {
        session.playNext(songs: chosen, in: player)
      } addToQueue: {
        session.append(songs: chosen, to: player)
      }
    } primaryAction: { indices in
      // Return plays from the first selected song, a double-click from the one it hit.
      if let hit = pointer.doubleClicked(in: indices) {
        selection = [hit]
        play(from: hit)
      } else if let first = indices.min() {
        play(from: first)
      }
    }
    .passesSpaceToPlayback()
    .clearsSelection(isEmpty: selection.isEmpty) { selection = [] }
    // The same places may hold other songs after a change.
    .onChange(of: songs) { selection = [] }
  }

  private func play(from index: Int) {
    guard songs.indices.contains(index) else { return }
    session.play(songs: songs, startAt: index, with: player)
  }
}

/// The row of the current song: its place in the queue while the queue still matches, else the song's first row.
func playlistPlayingIndex(_ songs: [RemoteSong], queue: [QueueEntry], currentIndex: Int?) -> Int? {
  guard let currentIndex, let songID = queue[safe: currentIndex]?.sourceID else { return nil }
  return songs[safe: currentIndex]?.id == songID ? currentIndex : songs.firstIndex { $0.id == songID }
}

private struct PlaylistSongRow: View {
  static let height: CGFloat = 48
  @Environment(ThemeModel.self) private var theme
  let song: RemoteSong
  let coverURL: URL?
  let isSelected: Bool
  /// Nil when another song is the current one.
  let isPlaying: Bool?
  let play: () -> Void
  @State private var isHovered = false

  var body: some View {
    let ink = RowInk(isSelected: isSelected)
    HStack(spacing: 12) {
      ArtworkImage(url: coverURL)
        .frame(width: 40, height: 40)
        .overlay {
          if isHovered { SmallCoverPlayButton(coverSize: 40, help: "Play from \(song.title)", action: play) }
        }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          if let isPlaying {
            CurrentTrackGlyph(isPlaying: isPlaying)
              .font(.system(size: 11))
              .foregroundStyle(ink(theme.page.fill))
          }
          Text(song.title)
            .font(.system(size: 15))
            .foregroundStyle(ink(isPlaying != nil ? theme.page.text : CodaInk.primary))
        }
        Text([song.artistName, song.albumName].compactMap(\.nonEmpty).joined(separator: " · "))
          .font(.system(size: 12))
          .foregroundStyle(ink(CodaInk.secondary))
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      Text(formatDuration(song.duration ?? 0))
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(ink(CodaInk.secondary))
    }
    .fadesWithTheme(theme.page)
    .frame(height: Self.height)
    .contentShape(Rectangle())
    .onHover { isHovered = $0 }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      [song.title, song.artistName, song.albumName, spokenDuration(song.duration ?? 0)].compactMap(\.nonEmpty)
        .joined(separator: ", "))
    .accessibilityValue(isPlaying.map { $0 ? "Playing" : "Paused" } ?? "")
  }
}
