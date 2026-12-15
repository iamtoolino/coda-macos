import CoreGraphics
import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Now Playing and Up Next")
struct UpNextTests {
  private func entry(_ title: String, album: String?, disc: Int? = nil) -> QueueEntry {
    .remoteSong(
      RemoteSong(
        id: title, title: title, album: album, artist: "Artist", albumId: album, discNumber: disc, duration: 90),
      streamURL: URL(filePath: "/\(title)"), cover: nil)
  }

  private func run(_ queue: [QueueEntry], at index: Int, playlist: String? = nil) -> UpNextRun {
    UpNextRun(queue: queue, currentIndex: index, playlistName: playlist)
  }

  @Test("BP-UI-13: an album of three songs in a row is the run, with the songs already played")
  func albumRun() {
    let queue = ["1", "2", "3"].map { entry($0, album: "A") } + [entry("4", album: "B"), entry("5", album: nil)]
    let run = run(queue, at: 2)
    #expect(run.kind == .album)
    #expect(run.title == "A")
    #expect(run.entries.map(\.title) == ["1", "2", "3"])
    #expect(run.facts(album: nil) == "3 songs · 5m")
    #expect(run.label(album: nil) == "Album")
    #expect(run.label(album: RemoteAlbum(id: "A", name: "A", releaseTypes: ["EP"])) == "EP")
  }

  @Test("BP-UI-13: songs outside album blocks belong together")
  func looseRun() {
    let queue =
      [entry("1", album: "A"), entry("2", album: nil), entry("3", album: "B"), entry("4", album: "B")]
      + ["5", "6", "7"].map { entry($0, album: "C") } + [entry("8", album: "D")]
    let first = run(queue, at: 2)
    #expect(first.kind == .songs)
    #expect(first.title == nil)
    #expect(first.label(album: nil) == "Up Next")
    #expect(first.entries.map(\.title) == ["1", "2", "3", "4"])
    #expect(run(queue, at: 7).entries.map(\.title) == ["8"])
  }

  @Test("BP-UI-13: a playlist is one run, whatever albums it holds")
  func playlistRun() {
    let queue = ["1", "2", "3"].map { entry($0, album: "A") } + [entry("4", album: "B")]
    let run = run(queue, at: 1, playlist: "Road Trip")
    #expect(run.kind == .playlist("Road Trip"))
    #expect(run.entries.count == 4)
    #expect(run.albumID == nil)
    #expect(run.rows.rows.count == 4)
  }

  @Test("BP-UI-13: the album's header is left out, its discs stay, and a drop below goes before the next song")
  func rows() {
    let queue =
      [entry("1", album: "A", disc: 1), entry("2", album: "A", disc: 1), entry("3", album: "A", disc: 2)]
      + [entry("4", album: "B")]
    let rows = run(queue, at: 0).rows
    #expect(rows.rows.map(\.id) == [.disc(queue[0].id), .song(queue[0].id), .song(queue[1].id), .disc(queue[2].id), .song(queue[2].id)])
    #expect(rows.insertionTarget(atRowOffset: 5) == queue[3].id)
    #expect(rows.insertionTarget(atRowOffset: 1) == queue[0].id)
    #expect(run(queue, at: 3).rows.insertionTarget(atRowOffset: 1) == nil)
  }

  @Test("REQ-UI-7: the window's size alone sets the cover's size and whether Up Next shows")
  func layout() {
    let regular = NowPlayingLayout(size: CGSize(width: 1_280, height: 768))
    #expect(regular.coverSize == 504)
    #expect(regular.upNextWidth == 440)
    #expect(NowPlayingLayout(size: CGSize(width: 824, height: 768)).upNextWidth == 320)
    #expect(NowPlayingLayout(size: CGSize(width: 824, height: 768)).coverSize == 360)
    #expect(NowPlayingLayout(size: CGSize(width: 823, height: 768)).upNextWidth == nil)
    #expect(NowPlayingLayout(size: CGSize(width: 2_560, height: 1_400)).coverSize == 600)
  }

  @MainActor
  @Test("BP-UI-13: the queue keeps its playlist's name until another queue, and Undo Clear Queue brings it back")
  func playlistName() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let songs = [entry("1", album: nil), entry("2", album: nil)]
    player.replaceQueue(songs, startsPlaying: false, playlistName: "Road Trip")
    player.playNext(entryIDs: [songs[1].id])
    #expect(player.playlistName == "Road Trip")
    let undo = UndoManager()
    player.clearQueue(undoManager: undo)
    #expect(player.playlistName == nil)
    undo.undo()
    #expect(player.playlistName == "Road Trip")
    player.enqueue([entry("3", album: nil)])
    #expect(player.playlistName == "Road Trip")
    for add in [{ player.enqueue($0) }, { player.insert($0, before: songs[0].id) }] as [([QueueEntry]) -> Void] {
      player.replaceQueue([songs[0]], startsPlaying: true, playlistName: "Road Trip")
      backend.emit(.finished)
      #expect(player.currentIndex == nil)
      #expect(player.playlistName == "Road Trip")
      add([entry("4", album: nil)])
      #expect(player.playlistName == nil)
    }
    player.replaceQueue(songs, startsPlaying: false)
    #expect(player.playlistName == nil)
  }
}
