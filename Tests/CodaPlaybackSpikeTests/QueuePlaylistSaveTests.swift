import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Saving the queue as a playlist")
struct QueuePlaylistSaveTests {
  private func entry(_ id: String, album: String?) -> QueueEntry {
    .remoteSong(
      RemoteSong(id: id, title: id, album: album, albumId: album, duration: 60), streamURL: URL(filePath: "/\(id)"),
      cover: nil)
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
  }

  @Test("BP-UI-14: the name comes from the albums, the line says what is saved")
  func words() throws {
    let two = [entry("1", album: "Omega"), entry("2", album: "Alpha"), entry("3", album: "Omega")]
    #expect(QueueSaveFacts.defaultName([two[0]]) == "Omega")
    #expect(QueueSaveFacts.defaultName(two) == "Omega, Alpha")
    #expect(QueueSaveFacts.defaultName(two + [entry("4", album: "Beta")]) == "Omega + 2 more")
    #expect(QueueSaveFacts.summary(two) == "2 albums, 3 songs, 3m")
    #expect(QueueSaveFacts.summary([entry("1", album: nil)]) == "1 song, 1m")
    let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
    #expect(QueueSaveFacts.defaultName([entry("1", album: nil)], today: day) == "Queue 2026-12-01")
  }

  @Test("BP-UI-14: a playlist that can't be saved keeps the sheet, with a message")
  func failedSave() async {
    let session = await StubServer.connectedSession(["getPlaylists": .refused])
    let saver = QueuePlaylistSaveCoordinator(session: session)
    saver.present(queue: [entry("1", album: "Omega")])
    #expect(saver.summary == "1 album, 1 song, 1m")
    saver.save()
    await waitUntil { saver.failureMessage != nil }
    #expect(saver.failureMessage != nil)
    #expect(saver.isPresented)
    saver.dismissFailure()
    #expect(saver.canSave)
  }

  @Test("REQ-QUEUE-1: a playlist of that name is replaced only after the question")
  func replacingAsks() async {
    let writes = Mutex<[String]>([])
    let playlist = #""id":"p","name":"omega","songCount":4"#
    let session = await StubServer.connectedSession([
      "getPlaylists": .reply { _ in #""playlists":{"playlist":[{\#(playlist)}]}"# },
      "getPlaylist": .reply { _ in #""playlist":{\#(playlist),"entry":[]}"# },
      "createPlaylist": .reply { _ in writes.withLock { $0.append("create") }; return #""playlist":{\#(playlist)}"# },
      "updatePlaylist": .reply { _ in writes.withLock { $0.append("update") }; return #""x":0"# },
    ])
    let saver = QueuePlaylistSaveCoordinator(session: session)
    saver.present(queue: [entry("1", album: "Omega")])
    saver.save()
    await waitUntil { saver.playlistToReplace != nil }
    #expect(saver.playlistToReplace?.id == "p")
    #expect(saver.phase == .ready)
    #expect(writes.withLock { $0 } == [])

    saver.save(replacing: "p")
    await waitUntil { !saver.isPresented }
    #expect(!saver.isPresented)
    #expect(writes.withLock { $0 } == ["update"])
  }

  @Test("REQ-QUEUE-1: a replacement that failed is tried again without a second question")
  func tryAgainKeepsTheAnswer() async {
    let updates = Mutex(0)
    let playlist = #""id":"p","name":"omega","songCount":4"#
    let session = await StubServer.connectedSession([
      "getPlaylists": .reply { _ in #""playlists":{"playlist":[{\#(playlist)}]}"# },
      "getPlaylist": .refused,
      "updatePlaylist": .reply { _ in updates.withLock { $0 += 1 }; return #""x":0"# },
    ])
    let saver = QueuePlaylistSaveCoordinator(session: session)
    saver.present(queue: [entry("1", album: "Omega")])
    saver.save(replacing: "p")
    await waitUntil { saver.failureMessage != nil }
    saver.dismissFailure()
    saver.tryAgain()
    await waitUntil { saver.phase != .saving }
    #expect(saver.failureMessage != nil)
    #expect(saver.playlistToReplace == nil)
    #expect(updates.withLock { $0 } == 0)
  }

  @Test("REQ-QUEUE-1: the sheet closes with its session, and the next one starts afresh")
  func sessionEnds() async {
    let session = await StubServer.connectedSession(["getPlaylists": .refused])
    let saver = QueuePlaylistSaveCoordinator(session: session)
    saver.present(queue: [entry("1", album: "Omega")])
    saver.save()
    await waitUntil { saver.failureMessage != nil }
    saver.sessionDidChange(to: nil)
    #expect(!saver.isPresented)
    #expect(saver.failureMessage == nil)
  }
}
