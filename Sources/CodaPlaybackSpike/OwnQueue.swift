import CryptoKit
import Foundation
import Synchronization

/// This Mac's queue as it is kept on disk (ADR-0008): songs by the server's ids and names. Stream and cover addresses
/// carry the login, so they are made again from the session.
struct OwnQueue: Codable, Equatable, Sendable {
  struct Entry: Codable, Equatable, Sendable {
    let song: RemoteSong
    let albumContinuationID: String?
  }

  /// Whose queue it is, as a digest: never the address or the name.
  let account: String
  let entries: [Entry]
  let currentIndex: Int
  let positionSeconds: Double
  let playlistName: String?

  /// A finished queue has no current song and starts again from its first (REQ-PLAY-7).
  @MainActor
  init(account: String, player: PlayerController) {
    self.account = account
    entries = player.queue.map { Entry(song: RemoteSong($0), albumContinuationID: $0.albumContinuationID) }
    currentIndex = player.currentIndex ?? 0
    positionSeconds = player.currentIndex != nil && player.position.isFinite ? max(0, player.position) : 0
    playlistName = player.playlistName
  }

  static func account(_ configuration: NavidromeConfiguration) -> String {
    digest("\(configuration.serverURL.absoluteString)\n\(configuration.username)")
  }

  static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

extension RemoteSong {
  /// What a queue entry knows of its song.
  init(_ entry: QueueEntry) {
    self.init(
      id: entry.sourceID, title: entry.title, album: entry.album, displayArtist: entry.artist, artists: entry.artists,
      displayAlbumArtist: entry.albumArtist, albumArtists: entry.albumArtists, isCompilation: entry.isCompilation,
      albumId: entry.albumID, track: entry.trackNumber, discNumber: entry.discNumber, discSubtitle: entry.discSubtitle,
      duration: entry.durationSeconds, replayGain: entry.replayGain, albumCoverArt: entry.cover?.id)
  }
}

/// The one file this Mac's queue is kept in. Writes go in order on a queue of their own, a newer one in place of one
/// that still waits; reading waits for them.
final class OwnQueueStore: Sendable {
  private let url: URL
  private let file = DispatchQueue(label: "io.github.iamtoolino.coda.own-queue", qos: .utility)
  /// Nil when nothing waits; a waiting nil deletes the file.
  private let waiting = Mutex<OwnQueue??>(nil)

  init(url: URL = URL.codaSupportDirectory.appending(path: "Queue.json")) { self.url = url }

  /// An empty queue and nil delete the file.
  func save(_ queue: OwnQueue?) {
    waiting.withLock { $0 = .some(queue) }
    file.async { [self] in
      guard let queue = waiting.withLock({ $0.take() }) else { return }
      guard let queue, !queue.entries.isEmpty else {
        try? FileManager.default.removeItem(at: url)
        return
      }
      try? JSONEncoder().encode(queue).writePrivately(to: url)
    }
  }

  /// Nil for another account's queue, and for a damaged file.
  func load(account: String) -> OwnQueue? {
    file.sync {
      guard let data = try? Data(contentsOf: url), let queue = try? JSONDecoder().decode(OwnQueue.self, from: data),
        queue.account == account, !queue.entries.isEmpty
      else { return nil }
      return queue
    }
  }

  /// Before Coda quits.
  func finishWriting() { file.sync {} }
}

extension URL {
  static var codaSupportDirectory: URL { .applicationSupportDirectory.appending(path: "Coda", directoryHint: .isDirectory) }
}

extension Data {
  /// Replaces the file at once, readable only by the user, in a folder only the user can open.
  func writePrivately(to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
