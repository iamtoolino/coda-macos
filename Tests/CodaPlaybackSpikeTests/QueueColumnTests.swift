import AppKit
import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Queue column")
@MainActor
struct QueueColumnTests {
  /// Album A (3 songs, two discs), a loose song, album B (3 songs), two songs of album C.
  private let entries: [QueueEntry] = [
    entry("a1", album: "A", disc: 1), entry("a2", album: "A", disc: 2), entry("a3", album: "A", disc: 2),
    entry("x", album: "X"),
    entry("b1", album: "B"), entry("b2", album: "B"), entry("b3", album: "B"),
    entry("c1", album: "C"), entry("c2", album: "C"),
  ]
  private var ids: [UUID] { entries.map(\.id) }

  @Test("BP-QG-2: songs dragged from a list land in the list's order, whichever was grabbed")
  func draggedSongsKeepTheirOrder() {
    func row(_ id: String, _ index: Int, artwork: String = "cover") -> QueueDropItem {
      .library(.song(id, canonicalAlbumArtworkID: artwork, listIndex: index))
    }
    #expect(
      libraryDropItems([row("c", 2), row("a", 0), row("b", 1)])
        == [.songs(["a", "b", "c"], canonicalAlbumArtworkID: "cover")])
    #expect(libraryDropItems([row("b", 1, artwork: "other"), row("a", 0)]).map(\.id) == ["a", "b"])
    #expect(libraryDropItems([.library(.album("x")), row("a", 0)]).map(\.id) == ["x", "a"])
  }

  @Test("REQ-QUEUE-2: three songs of an album in a row show as an album; one or two are plain rows")
  func rows() {
    let rows = QueueRows(entries).rows
    #expect(rows.map(\.id) == [
      .album(ids[0]), .disc(ids[0]), .song(ids[0]), .disc(ids[1]), .song(ids[1]), .song(ids[2]),
      .song(ids[3]),
      .album(ids[4]), .song(ids[4]), .song(ids[5]), .song(ids[6]),
      .song(ids[7]), .song(ids[8]),
    ])
    #expect(rows[0].entryIDs == Array(ids[0..<3]))
    #expect(rows[3].entryIDs == [ids[1], ids[2]])
    let loose = rows.filter { if case .looseSong = $0.content { true } else { false } }
    #expect(loose.map(\.id) == [.song(ids[3]), .song(ids[7]), .song(ids[8])])
  }

  @Test("BP-QG-2: a header shows selected exactly while all its songs are, and a click on it selects them")
  func headerSelection() {
    let rows = QueueRows(entries)
    let albumA = Set(ids[0..<3])
    let albumB = Set(ids[4..<7])
    #expect(rows.selectionRows(for: albumA) == [
      .album(ids[0]), .disc(ids[0]), .disc(ids[1]), .song(ids[0]), .song(ids[1]), .song(ids[2]),
    ])
    #expect(rows.selectionRows(for: [ids[1], ids[4]]) == [.song(ids[1]), .song(ids[4])])
    func select(_ selection: Set<QueueRowID>, after songs: Set<UUID>) -> Set<UUID> {
      rows.songs(selecting: selection, previous: rows.selectionRows(for: songs))
    }
    // A click on a header, also on one already selected.
    #expect(select([.album(ids[0])], after: [ids[5]]) == albumA)
    #expect(select([.album(ids[0])], after: albumA) == albumA)
    #expect(select([.disc(ids[1])], after: albumA) == [ids[1], ids[2]])
    // A click on one song of a selected album.
    #expect(select([.song(ids[1])], after: albumA) == [ids[1]])
    // ⌘-click on a header: in, and out again; partly selected, all of it.
    let both = select(rows.selectionRows(for: albumA).union([.album(ids[4])]), after: albumA)
    #expect(both == albumA.union(albumB))
    #expect(select(rows.selectionRows(for: both).subtracting([.album(ids[0])]), after: both) == albumB)
    #expect(select([.song(ids[4]), .album(ids[4])], after: [ids[4]]) == albumB)
    // ⌘-click on a song of a selected album: the song and the header go.
    #expect(select(rows.selectionRows(for: albumB).subtracting([.song(ids[5])]), after: albumB) == [ids[4], ids[6]])
    // ⌘-click on a disc's only song, and a click on that disc's heading, which leaves the same rows.
    let disc1 = rows.selectionRows(for: [ids[0]])
    #expect(rows.songs(selecting: [.disc(ids[0])], previous: disc1, clickedSong: ids[0]).isEmpty)
    #expect(rows.songs(selecting: [.disc(ids[0])], previous: disc1) == [ids[0]])
    // ⇧ from a2 to album B's header, and to its second song.
    let range: Set<QueueRowID> = [.song(ids[1]), .song(ids[2]), .song(ids[3]), .album(ids[4])]
    #expect(select(range, after: [ids[1]]) == Set(ids[1..<7]))
    #expect(select(range.union([.song(ids[4]), .song(ids[5])]), after: [ids[1]]) == Set(ids[1..<6]))
  }

  @Test("BP-QG-2: a menu is a header's only when the rows are exactly its songs")
  func headerOfRows() {
    let rows = QueueRows(entries)
    #expect(rows.entryIDs(for: [.album(ids[4]), .song(ids[3])]) == Array(ids[3..<7]))
    #expect(rows.header(standingFor: rows.selectionRows(for: Set(ids[0..<3])))?.id == .album(ids[0]))
    #expect(rows.header(standingFor: [.disc(ids[1])])?.id == .disc(ids[1]))
    #expect(rows.header(standingFor: [.album(ids[4]), .song(ids[3])]) == nil)
  }

  @Test("REQ-QUEUE-1: a drop goes before the next song that isn't being dragged")
  func drop() {
    let rows = QueueRows(entries)
    #expect(rows.insertionTarget(atRowOffset: 0) == ids[0])
    #expect(rows.insertionTarget(atRowOffset: 3) == ids[1])
    #expect(rows.insertionTarget(atRowOffset: 7) == ids[4])
    #expect(rows.insertionTarget(atRowOffset: rows.rows.count) == nil)
    // Album A, dropped just under its own header, stays where it is.
    let target = rows.insertionTarget(atRowOffset: 1, dragging: Set(ids[0..<3]))
    #expect(target == ids[3])
    #expect(reorderedQueueIDs(ids, moving: Array(ids[0..<3]), before: target) == nil)
  }

  @Test("REQ-QUEUE-1: several dragged rows move each song once, in queue order")
  func draggedSongs() {
    let items: [QueueDropItem] = [.reorder([ids[4], ids[5]]), .reorder([ids[5]]), .reorder([ids[0]]), .reorder([ids[3]])]
    #expect(queueDraggedEntryIDs(items, order: ids) == [ids[0], ids[3], ids[4], ids[5]])
    #expect(queueDraggedEntryIDs([.library(.album("A"))], order: ids).isEmpty)
  }

  @Test("REQ-QUEUE-1: Play Next moves songs behind the current one, never the current one")
  func playNext() {
    let moved = queuePlayNext([ids[0], ids[3], ids[4]], order: ids, currentIndex: 3)
    #expect(moved.moving == [ids[0], ids[4]])
    #expect(moved.before == ids[5])
    #expect(queuePlayNext([ids[0]], order: Array(ids[0...1]), currentIndex: 1).before == nil)
  }

  @Test("REQ-QUEUE-3: the column is shown until the user hides it, and stays as left")
  func remembered() throws {
    let name = "QueueColumnTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let column = QueueColumn(defaults: defaults)
    #expect(column.isShown)
    column.isShown = false
    #expect(!QueueColumn(defaults: defaults).isShown)
    column.goToCurrentSong()
    #expect(column.isShown && column.currentSongRequest == 1)
  }

  @Test("BP-UI-3: only a plain click on no row clears the selection")
  func emptyAreaClick() {
    #expect(clickClearsSelection(rowUnderPointer: -1, modifiers: []))
    #expect(clickClearsSelection(rowUnderPointer: -1, modifiers: [.capsLock, .function, .option]))
    #expect(!clickClearsSelection(rowUnderPointer: 0, modifiers: []))
    for modifier: NSEvent.ModifierFlags in [.command, .shift, .control] {
      #expect(!clickClearsSelection(rowUnderPointer: -1, modifiers: modifier))
    }
  }

  private static func entry(_ song: String, album: String, disc: Int = 1) -> QueueEntry {
    QueueEntry(
      sourceID: song, url: URL(string: "https://music.example.test/\(song)")!, title: song, album: album,
      albumID: album, trackNumber: 1, discNumber: disc, durationSeconds: 60)
  }
}
