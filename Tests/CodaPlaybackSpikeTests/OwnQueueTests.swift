import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

/// Which queue Coda starts with (ADR-0008).
@MainActor
@Suite("This Mac's own queue")
struct OwnQueueTests {
  private let url = URL.temporaryDirectory.appending(path: "coda-own-queue-\(UUID().uuidString)/Queue.json")
  private let songs = ["1", "2", "3"].map {
    RemoteSong(
      id: $0, title: "Song \($0)", album: "A", artist: "B", artists: [RemoteArtistReference(id: "b", name: "B")],
      displayAlbumArtist: "C", albumArtists: [RemoteArtistReference(id: "c", name: "C")], isCompilation: true, albumId: "a", track: Int($0), duration: 200,
      replayGain: ReplayGainMetadata(trackGain: -3), albumCoverArt: "cover")
  }
  private nonisolated static let others =
    #""playQueue":{"changedBy":"Coda on a phone","changed":"2026-01-01T00:00:00Z","entry":[{"id":"9","title":"Nine"}]}"#
  private nonisolated static let ours =
    #""playQueue":{"changedBy":"\#(NavidromeConfiguration.clientName)","entry":[{"id":"8","title":"Eight"}]}"#

  /// Coda as it starts: the queue is empty until the session connects.
  private func launch(
    _ session: AppSession, username: String = "listener", defaults: UserDefaults? = nil
  ) async -> (player: PlayerController, coordinator: QueueHandoffCoordinator) {
    let player = PlayerController(backend: TestPlaybackBackend())
    let coordinator = QueueHandoffCoordinator(
      session: session, player: player, ownQueues: OwnQueueStore(url: url), defaults: defaults)
    await logIn(session, username: username)
    return (player, coordinator)
  }

  private func logIn(_ session: AppSession, username: String = "listener", password: String = "secret") async {
    await session.logIn(
      server: session.configuration!.serverURL.absoluteString, username: username, password: password)
    await settle()
  }

  /// Lets what the player and the session published arrive.
  private func settle() async {
    for _ in 0..<20 { await Task.yield() }
  }

  /// Clears the queue as one event of the user's, which is over.
  private func clearing(_ player: PlayerController) -> UndoManager {
    let undo = UndoManager()
    undo.groupsByEvent = false
    undo.beginUndoGrouping()
    player.clearQueue(undoManager: undo)
    undo.endUndoGrouping()
    return undo
  }

  @Test("REQ-QUEUE-5: the queue comes back after a restart, paused where it was")
  func comesBack() async {
    let session = await StubServer.connectedSession()
    let before = await launch(session)
    session.play(
      songs: songs, startAt: 1, positionMilliseconds: 42_000, startsPlaying: false, albumContinuationID: "a",
      playlistName: "P", with: before.player)
    await settle()
    before.coordinator.keepOwnQueueBeforeQuitting()

    let after = await launch(session)
    #expect(after.player.queue.map(\.sourceID) == ["1", "2", "3"])
    #expect(after.player.currentIndex == 1)
    #expect(after.player.position == 42)
    #expect(!after.player.isPlaying)
    #expect(after.player.playlistName == "P")
    for (old, new) in zip(before.player.queue, after.player.queue) {
      #expect(old.title == new.title && old.album == new.album && old.albumID == new.albumID)
      #expect(old.artistCredit == new.artistCredit && old.albumArtist == new.albumArtist)
      #expect(old.albumArtists == new.albumArtists && old.isCompilation == new.isCompilation)
      #expect(old.trackNumber == new.trackNumber && old.durationSeconds == new.durationSeconds)
      #expect(old.url.path == new.url.path && old.cover == new.cover)
      #expect(old.replayGain == new.replayGain && old.albumContinuationID == new.albumContinuationID)
    }
  }

  @Test("REQ-QUEUE-4: another client's queue is offered beside this Mac's own, and not written over")
  func othersAreOffered() async {
    let saves = Mutex(0)
    let session = await StubServer.connectedSession([
      "getPlayQueue": .fields(Self.others),
      "savePlayQueue": .reply { _ in
        saves.withLock { $0 += 1 }
        return #""x":0"#
      },
    ])
    let before = await launch(session)
    session.play(songs: songs, startsPlaying: false, with: before.player)
    before.coordinator.keepOwnQueueBeforeQuitting()
    // Nothing is left to send from before the restart.
    try? await Task.sleep(for: .milliseconds(100))
    saves.withLock { $0 = 0 }

    let after = await launch(session)
    await after.coordinator.refreshRemoteQueue()
    await settle()
    #expect(after.player.queue.map(\.sourceID) == ["1", "2", "3"])
    #expect(after.coordinator.continueQueue?.songs.map(\.id) == ["9"])
    #expect(after.coordinator.prepareTerminationSave() == nil)
    #expect(saves.withLock { $0 } == 0)
    after.coordinator.declineOffer()
    #expect(after.player.queue.count == 3)

    after.player.play()
    for _ in 0..<100 where saves.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(50)) }
    #expect(saves.withLock { $0 } > 0)
  }

  @Test("REQ-QUEUE-5: this Mac's own queue wins over the one it saved on the server")
  func ownWinsOverServer() async {
    let session = await StubServer.connectedSession(["getPlayQueue": .fields(Self.ours)])
    let before = await launch(session)
    session.play(songs: songs, startsPlaying: false, with: before.player)
    before.coordinator.keepOwnQueueBeforeQuitting()
    let after = await launch(session)
    await after.coordinator.refreshRemoteQueue()
    #expect(after.player.queue.map(\.sourceID) == ["1", "2", "3"])
    #expect(after.coordinator.continueQueue == nil)
  }

  @Test("REQ-QUEUE-5: without a kept queue the server's copy comes back, also when the first read fails")
  func serverCopyAfterFailedRead() async {
    let reads = Mutex(0)
    let session = await StubServer.connectedSession([
      "getPlayQueue": .reply { _ in
        reads.withLock { $0 += 1; return $0 } == 1 ? #""playQueue":0"# : Self.ours
      }
    ])
    let started = await launch(session)
    await started.coordinator.refreshRemoteQueue()
    #expect(started.player.queue.isEmpty)
    await started.coordinator.refreshRemoteQueue()
    #expect(started.player.queue.map(\.sourceID) == ["8"])
  }

  @Test("ADR-0008: the server's copy is kept here, and not written back until it is played")
  func serverCopyIsNotWrittenBack() async {
    let saves = Mutex(0)
    let session = await StubServer.connectedSession([
      "getPlayQueue": .fields(Self.ours),
      "savePlayQueue": .reply { _ in saves.withLock { $0 += 1 }; return #""x":0"# },
    ])
    let started = await launch(session)
    await started.coordinator.refreshRemoteQueue()
    #expect(started.player.queue.map(\.sourceID) == ["8"])
    await settle()
    await waitUntil { FileManager.default.fileExists(atPath: url.path) }
    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(started.coordinator.prepareTerminationSave() == nil)
    try? await Task.sleep(for: .milliseconds(100))
    #expect(saves.withLock { $0 } == 0)
    started.player.play()
    await waitUntil { saves.withLock { $0 } > 0 }
    #expect(saves.withLock { $0 } > 0)
  }

  @Test("ADR-0008: quitting while paused doesn't write over what another client saved meanwhile")
  func quittingPaused() async {
    let saves = StubServer.Held()
    let session = await StubServer.connectedSession(["savePlayQueue": .held(saves)])
    let started = await launch(session)
    session.play(songs: songs, with: started.player)
    await settle()
    #expect(started.coordinator.prepareTerminationSave() != nil)

    started.player.pause()
    await waitUntil { saves.count == 1 }
    saves.answerFirst()
    try? await Task.sleep(for: .milliseconds(100))
    #expect(started.coordinator.prepareTerminationSave() == nil)

    started.player.play()
    await settle()
    started.player.pause()
    await waitUntil { saves.count == 1 }
    #expect(started.coordinator.prepareTerminationSave() != nil, "the pause is not saved yet")
    saves.answerFirst()
  }

  @Test("ADR-0008: connecting again while playing goes on saving")
  func reconnectingWhilePlaying() async {
    let session = await StubServer.connectedSession()
    let started = await launch(session)
    session.play(songs: songs, with: started.player)
    await settle()
    await session.logIn(
      server: session.configuration!.serverURL.absoluteString, username: "listener", password: "secret")
    await settle()
    #expect(started.player.isPlaying)
    #expect(started.coordinator.prepareTerminationSave() != nil)
  }

  @Test("REQ-QUEUE-5: Clear Queue deletes the kept queue, and undoing it keeps it again")
  func cleared() async {
    let session = await StubServer.connectedSession()
    let before = await launch(session)
    session.play(songs: songs, startsPlaying: false, with: before.player)
    before.coordinator.keepOwnQueueBeforeQuitting()
    let after = await launch(session)
    #expect(after.player.queue.count == 3)
    let undo = UndoManager()
    after.player.clearQueue(undoManager: undo)
    // Another store doesn't wait for the delete on its way in this one.
    let account = OwnQueue.account(session.configuration!)
    await waitUntil { OwnQueueStore(url: url).load(account: account) == nil }
    #expect(OwnQueueStore(url: url).load(account: account) == nil)
    after.coordinator.keepOwnQueueBeforeQuitting()
    #expect(!FileManager.default.fileExists(atPath: url.path))
    undo.undo()
    await settle()
    after.coordinator.keepOwnQueueBeforeQuitting()
    #expect(FileManager.default.fileExists(atPath: url.path))
  }

  @Test("ADR-0008: another account starts with its own queue, not this one's")
  func anotherAccount() async {
    let session = await StubServer.connectedSession(["getPlayQueue": .fields(Self.ours)])
    let first = await launch(session)
    session.play(songs: songs, startsPlaying: false, with: first.player)
    await settle()
    let server = session.configuration!.serverURL.absoluteString
    await session.logIn(server: server, username: "another", password: "secret")
    await settle()
    #expect(first.player.queue.isEmpty)
    await first.coordinator.refreshRemoteQueue()
    #expect(first.player.queue.map(\.sourceID) == ["8"])
    first.coordinator.keepOwnQueueBeforeQuitting()
    let after = await launch(session, username: "another")
    #expect(after.player.queue.map(\.sourceID) == ["8"])
  }

  @Test("ADR-0008: Undo Clear Queue stays for the same login, and goes with another login or account")
  func undoAfterReconnecting() async {
    for (username, password, stays) in [
      ("listener", "secret", true), ("listener", "changed", false), ("another", "secret", false),
    ] {
      let session = await StubServer.connectedSession()
      let started = await launch(session)
      session.play(songs: songs, startsPlaying: false, with: started.player)
      let undo = clearing(started.player)
      await settle()
      await logIn(session, username: username, password: password)
      #expect(undo.canUndo == stays)
      undo.undo()
      #expect(started.player.queue.count == (stays ? 3 : 0))
    }
  }

  @Test("ADR-0008: Undo Clear Queue, and Redo, go with signing out")
  func undoAfterSigningOut() async {
    for undoes in [false, true] {
      let session = await StubServer.connectedSession()
      let started = await launch(session)
      session.play(songs: songs, startsPlaying: false, with: started.player)
      let undo = clearing(started.player)
      if undoes { undo.undo() }
      #expect(undoes ? undo.canRedo : undo.canUndo)
      await session.signOut()
      #expect(!undo.canUndo && !undo.canRedo)
    }
  }

  @Test("REQ-QUEUE-4: Not Now lasts over reconnecting and restarting, until a client saves again or the user signs out")
  func notNowLasts() async throws {
    let suite = "coda-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let saved = Mutex(Self.others)
    let session = await StubServer.connectedSession(["getPlayQueue": .reply { _ in saved.withLock { $0 } }])
    let first = await launch(session, defaults: defaults)
    await first.coordinator.refreshRemoteQueue()
    #expect(first.coordinator.continueQueue != nil)
    first.coordinator.declineOffer()

    await logIn(session)
    await first.coordinator.refreshRemoteQueue()
    #expect(first.coordinator.continueQueue == nil)
    let second = await launch(session, defaults: defaults)
    await second.coordinator.refreshRemoteQueue()
    #expect(second.coordinator.continueQueue == nil)
    let kept = try #require(defaults.string(forKey: QueueHandoffCoordinator.declinedQueueKey))
    #expect(kept.count == 64 && kept.allSatisfy(\.isHexDigit), "a digest only (REQ-PRIV-2)")

    // Another account has not been asked.
    await logIn(session, username: "another")
    await second.coordinator.refreshRemoteQueue()
    #expect(second.coordinator.continueQueue != nil)

    // The same songs, saved again.
    await logIn(session)
    saved.withLock { $0 = $0.replacing("2026-01-01", with: "2026-01-02") }
    await second.coordinator.refreshRemoteQueue()
    #expect(second.coordinator.continueQueue != nil)
    second.coordinator.declineOffer()
    #expect(defaults.string(forKey: QueueHandoffCoordinator.declinedQueueKey) != kept)

    await session.signOut()
    #expect(defaults.string(forKey: QueueHandoffCoordinator.declinedQueueKey) == nil)
  }

  @Test("ADR-0008: the newest write wins, also over a delete before it")
  func newestWriteWins() async {
    let session = await StubServer.connectedSession()
    let player = PlayerController(backend: TestPlaybackBackend())
    session.play(songs: songs, startsPlaying: false, with: player)
    let store = OwnQueueStore(url: url)
    let queue = OwnQueue(account: "a", player: player)
    for _ in 0..<50 {
      store.save(queue)
      store.save(nil)
      store.save(queue)
    }
    #expect(store.load(account: "a") == queue)
    store.save(nil)
    #expect(store.load(account: "a") == nil)
  }

  @Test("REQ-QUEUE-5: a finished queue is kept and starts again from its first song")
  func finished() async {
    let session = await StubServer.connectedSession()
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let account = OwnQueue.account(session.configuration!)
    session.play(songs: songs, startAt: 2, positionMilliseconds: 9_000, with: player)
    backend.eventHandler?(.finished)
    let finished = OwnQueue(account: account, player: player)
    #expect(finished.entries.count == 3)
    #expect(finished.currentIndex == 0)
    #expect(finished.positionSeconds == 0)

    let store = OwnQueueStore(url: url)
    store.save(finished)
    #expect(store.load(account: account) == finished)
    let after = await launch(session)
    #expect(after.player.queue.count == 3)
    #expect(after.player.currentIndex == 0)
  }

  @Test("REQ-PRIV-4: the file names no server or login, and is for this account and user only")
  func privateFile() async throws {
    let session = await StubServer.connectedSession()
    let player = PlayerController(backend: TestPlaybackBackend())
    session.play(songs: songs, startsPlaying: false, with: player)
    let store = OwnQueueStore(url: url)
    store.save(OwnQueue(account: OwnQueue.account(session.configuration!), player: player))
    store.finishWriting()
    let text = try String(contentsOf: url, encoding: .utf8)
    for secret in [session.configuration!.serverURL.host()!, "listener", "secret", "http"] {
      #expect(!text.contains(secret))
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(store.load(account: "another") == nil)
    try Data("{".utf8).write(to: url)
    #expect(store.load(account: OwnQueue.account(session.configuration!)) == nil)
  }
}
