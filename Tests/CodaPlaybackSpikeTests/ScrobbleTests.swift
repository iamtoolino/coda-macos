import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Scrobbling")
struct ScrobbleTests {
  private let songs = ["1", "2"].map { RemoteSong(id: $0, title: $0) }

  /// `reports` names what the server heard: "now" for a song that plays, "played" for one that ended.
  private func start() async -> (
    session: AppSession, player: PlayerController, backend: TestPlaybackBackend, scrobbler: ScrobbleCoordinator,
    reports: @MainActor () -> [String]
  ) {
    let reports = Reports()
    let session = await StubServer.connectedSession([
      "scrobble": .reply { query in
        reports.all.withLock { $0.append((query["submission"] == "true" ? "played " : "now ") + (query["id"] ?? "")) }
        return #""x":0"#
      }
    ])
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let scrobbler = ScrobbleCoordinator(session: session, player: player)
    return (session, player, backend, scrobbler, { reports.all.withLock { $0 } })
  }

  @Test("REQ-PLAY-3: a song put back paused is reported once it plays, and once however often it is paused")
  func restoredSong() async {
    let coda = await start()
    coda.session.play(songs: songs, startsPlaying: false, with: coda.player)
    coda.player.next()
    try? await Task.sleep(for: .milliseconds(100))
    #expect(coda.reports() == [])
    coda.player.play()
    await waitUntil { !coda.reports().isEmpty }
    coda.player.pause()
    try? await Task.sleep(for: .milliseconds(20))
    coda.player.play()
    try? await Task.sleep(for: .milliseconds(100))
    #expect(coda.reports() == ["now 2"])
  }

  @Test("REQ-PLAY-3: each song is reported as it starts and as it ends, also the same one played again")
  func songAfterSong() async {
    let coda = await start()
    coda.session.play(songs: songs, with: coda.player)
    await waitUntil { coda.reports().count == 1 }
    coda.backend.emit(.automaticallyAdvanced)
    await waitUntil { coda.reports().count == 3 }
    #expect(coda.reports().first == "now 1")
    #expect(Set(coda.reports()) == ["now 1", "played 1", "now 2"])
    coda.player.play(index: 1)
    await waitUntil { coda.reports().count == 4 }
    #expect(coda.reports().last == "now 2")
  }
}

private final class Reports: Sendable {
  let all = Mutex<[String]>([])
}
