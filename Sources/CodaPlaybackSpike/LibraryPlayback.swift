import Foundation

/// What a menu or button does with songs from the library.
enum QueueAction: Equatable {
  case play
  case shuffle
  case playNext
  case addToQueue
}

/// Playing albums that are known by their names only: their songs are read first.
extension AppSession {
  func perform(_ action: QueueAction, albums: [RemoteAlbum], in player: PlayerController) {
    readThenPlay(startsPlaying: action == .play || action == .shuffle, in: player) { session in
      let prepared = try await session.prepareQueueSongs(for: albums)
      return {
        session.perform(
          action, songs: prepared.songs, canonicalAlbumArtworkIDsBySongID: prepared.canonicalArtworkIDsBySongID,
          in: player)
      }
    }
  }

  /// The artist's own albums, in the order of the artist's page or the newest release first.
  func perform(_ action: QueueAction, artistID: String, newestFirst: Bool, in player: PlayerController) {
    readThenPlay(startsPlaying: action == .play || action == .shuffle, in: player) { session in
      guard let page = try await session.readArtistPage(id: artistID) else { return {} }
      let own = Discography(page, newestFirst: Discography.savedOrderIsNewestFirst).own
      let prepared = try await session.prepareQueueSongs(for: newestFirst ? own.byReleaseDate(newestFirst: true) : own)
      return {
        session.perform(
          action, songs: prepared.songs, canonicalAlbumArtworkIDsBySongID: prepared.canonicalArtworkIDsBySongID,
          in: player)
      }
    }
  }

  func perform(_ action: QueueAction, playlistID: String, in player: PlayerController) {
    readThenPlay(startsPlaying: action == .play || action == .shuffle, in: player) { session in
      guard let playlist = try await session.readPlaylist(id: playlistID) else { return {} }
      return { session.perform(action, songs: playlist.songs, playlistName: playlist.name, in: player) }
    }
  }

  func perform(
    _ action: QueueAction, songs: [RemoteSong], canonicalAlbumArtworkIDsBySongID artworkIDs: [String: String] = [:],
    playlistName: String? = nil, in player: PlayerController
  ) {
    // Nothing to play leaves the queue as it is.
    guard !songs.isEmpty else { return }
    switch action {
    case .play, .shuffle:
      play(
        songs: action == .shuffle ? songs.shuffled() : songs, canonicalAlbumArtworkIDsBySongID: artworkIDs,
        playlistName: playlistName, with: player)
    case .playNext: playNext(songs: songs, canonicalAlbumArtworkIDsBySongID: artworkIDs, in: player)
    case .addToQueue: append(songs: songs, canonicalAlbumArtworkIDsBySongID: artworkIDs, to: player)
    }
  }

  /// The album's page, with what is known of it already.
  func open(_ album: RemoteAlbum, in navigation: LibraryNavigation) {
    noteOpenedAlbum(album)
    navigation.open(.album(album.id))
  }

  /// The song's album from that song on, or the song alone when it has no album.
  func playAlbum(from song: RemoteSong, in player: PlayerController) {
    guard let albumID = song.albumId?.nonEmpty else { return perform(.play, songs: [song], in: player) }
    readThenPlay(startsPlaying: true, in: player) { session in
      guard let page = try await session.readAlbumPage(id: albumID) else { return {} }
      return {
        session.play(
          songs: page.songs, startAt: page.songs.firstIndex { $0.id == song.id } ?? 0,
          canonicalAlbumArtworkID: page.album.artworkID, with: player)
      }
    }
  }

  /// ▶ on a cover: goes on where the user left the album, else plays it from its start (BP-UI-7).
  func play(_ album: RemoteAlbum, unfinished: AlbumResumeItem?, in player: PlayerController) {
    if let unfinished {
      resume(unfinished, with: player)
    } else {
      perform(.play, albums: [album], in: player)
    }
  }

  /// Goes on with an unfinished album (BP-AR-1), or plays it from its start when the saved song is gone.
  func resume(_ item: AlbumResumeItem, with player: PlayerController) {
    readThenPlay(startsPlaying: true, in: player) { session in
      guard let page = try await session.readAlbumPage(id: item.album.id) else { return {} }
      let point = AlbumResumePoint(item, in: page)
      return {
        session.play(
          songs: page.songs, startAt: point?.index ?? 0, canonicalAlbumArtworkID: page.album.artworkID,
          albumContinuationID: point == nil ? nil : page.album.id, with: player)
      }
    }
  }

  /// Another queue meanwhile wins over a slow answer. Additions arrive in the order they were asked for.
  private func readThenPlay(
    startsPlaying: Bool, in player: PlayerController,
    read: @escaping @MainActor (AppSession) async throws -> @MainActor () -> Void
  ) {
    guard let request = sessionRequestContext() else { return }
    if startsPlaying { playRequests += 1 }
    let number = playRequests, queue = player.queueReplacements
    let isWanted = {
      self.isCurrent(request)
        && (!startsPlaying || number == self.playRequests && queue == player.queueReplacements)
    }
    let earlier = startsPlaying ? nil : lastAddition
    let task = Task {
      let result: Result<@MainActor () -> Void, Error>
      do { result = .success(try await read(self)) } catch { result = .failure(error) }
      await earlier?.value
      guard isWanted() else { return }
      switch result {
      case .success(let perform): perform()
      case .failure(let error): player.report(error: error)
      }
    }
    if !startsPlaying { lastAddition = task }
  }
}
