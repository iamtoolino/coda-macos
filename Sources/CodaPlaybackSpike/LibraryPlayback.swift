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

  func perform(
    _ action: QueueAction, songs: [RemoteSong], canonicalAlbumArtworkIDsBySongID artworkIDs: [String: String] = [:],
    in player: PlayerController
  ) {
    switch action {
    case .play: play(songs: songs, canonicalAlbumArtworkIDsBySongID: artworkIDs, with: player)
    case .shuffle: play(songs: songs.shuffled(), canonicalAlbumArtworkIDsBySongID: artworkIDs, with: player)
    case .playNext: playNext(songs: songs, canonicalAlbumArtworkIDsBySongID: artworkIDs, in: player)
    case .addToQueue: append(songs: songs, canonicalAlbumArtworkIDsBySongID: artworkIDs, to: player)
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

  /// Something played meanwhile wins over a slow answer.
  private func readThenPlay(
    startsPlaying: Bool, in player: PlayerController,
    read: @escaping @MainActor (AppSession) async throws -> @MainActor () -> Void
  ) {
    guard let request = sessionRequestContext() else { return }
    if startsPlaying { playRequests += 1 }
    let number = playRequests
    Task {
      do {
        let perform = try await read(self)
        guard isCurrent(request), !startsPlaying || number == playRequests else { return }
        perform()
      } catch {
        guard isCurrent(request) else { return }
        player.report(error: error)
      }
    }
  }
}
