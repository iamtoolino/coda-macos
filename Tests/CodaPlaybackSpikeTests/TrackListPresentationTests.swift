import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Track list presentation")
@MainActor
struct TrackListPresentationTests {
  @Test("Queue and playlist share boundaries without sorting or collapsing duplicate songs")
  func sharedBoundaries() {
    let albumIDs: [String?] = ["A", "A", "B", "A", "A", nil, " ", "C"]
    let entries = albumIDs.enumerated().map { entry("song-\($0.offset % 2)", albumID: $0.element) }
    let songs = albumIDs.enumerated().map {
      RemoteSong(id: "song-\($0.offset % 2)", title: "Track", albumId: $0.element)
    }
    let expected = [0..<2, 2..<3, 3..<5, 5..<6, 6..<7, 7..<8]
    let groups = AlbumSequenceResolver.groups(albumIDs: albumIDs)
    #expect(groups.map(\.range) == expected)
    #expect(groups.map(\.isAlbumSequence) == [true, false, true, false, false, false])
    let queue = queueGroups(entries)
    let playlist = playlistGroups(songs)
    #expect(queue.map(\.entryIDs) == expected.map { Array(entries[$0]).map(\.id) })
    #expect(playlist.map { $0.songs.map(\.index) } == expected.map(Array.init))
    #expect(playlist.map(\.isStandalone) == [false, true, false, true, true, true])
    #expect(queue.flatMap(\.entryIDs) == entries.map(\.id))
    #expect(playlist.flatMap(\.songs).map(\.song.id) == songs.map(\.id))
    #expect(Set(playlist.flatMap(\.songs).map(\.id)).count == songs.count)
    for index in entries.indices {
      let group = groups.first { $0.range.contains(index) }!
      #expect(group.isAlbumSequence
        == AlbumSequenceResolver.context(in: entries, at: index)?.isAlbumSequence)
    }
  }

  @Test("BP-QG-3: an album header shows the album's own year, and none before it is known")
  func albumHeaderYear() throws {
    let song = RemoteSong(id: "one", title: "One", albumId: "A", duration: 60, year: 2003)
    let playlist = try #require(playlistGroups([song, song]).first)
    let url = try #require(URL(string: "https://example.test/stream"))
    let queue = try #require(queueGroups((0..<2).map { _ in
      QueueEntry.remoteSong(song, streamURL: url, cover: nil)
    }).first)
    let album = RemoteAlbum(id: "A", name: "Album", year: 2004)
    #expect(!queue.detail(album: nil).contains("2003"))
    #expect(queue.detail(album: album) == "2004 · " + queue.detail(album: nil))
    #expect(playlist.detail(album: album) == queue.detail(album: album))
  }

  @Test("Separately appended copies merge and header actions cover the visible group")
  func appendedCopies() throws {
    let player = PlayerController(backend: TestPlaybackBackend())
    let first = [entry("one", albumID: "A"), entry("two", albumID: "A")]
    let second = [entry("one", albumID: "A"), entry("two", albumID: "A")]
    player.enqueue(first)
    player.enqueue(second)
    let group = try #require(queueGroups(player.queue).first)
    #expect(queueGroups(player.queue).count == 1)
    #expect(group.entryIDs == (first + second).map(\.id))
    #expect(Set(group.entryIDs).count == 4)
    player.remove(entryIDs: group.entryIDs)
    #expect(player.queue.isEmpty)
  }

  @Test("Moving a track out and back splits and reunites presentation without restarting playback")
  func splitAndReunite() throws {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let a = entry("a", albumID: "A")
    let b = entry("b", albumID: "A")
    let other = entry("other", albumID: "B")
    player.replaceQueue([a, b, other], startsPlaying: true)
    let occurrence = player.playbackOccurrenceID
    #expect(player.move(entryIDs: [b.id], before: nil))
    #expect(queueGroups(player.queue).map(\.entryIDs) == [[a.id], [other.id], [b.id]])
    #expect(player.move(entryIDs: [b.id], before: other.id))
    #expect(queueGroups(player.queue).map(\.entryIDs) == [[a.id, b.id], [other.id]])
    #expect(player.playbackOccurrenceID == occurrence)
    #expect(player.currentEntry?.id == a.id)
    #expect(backend.loadCalls.count == 1)
    player.remove(entryIDs: [b.id])
    #expect(queueGroups(player.queue).allSatisfy { $0.entries.count == 1 })
    #expect(AlbumSequenceResolver.context(in: player.queue, at: 0)?.isAlbumSequence == false)
    #expect(player.currentAlbumSequence?.isAlbumSequence == true)
  }

  @Test("Album identity is independent of track numbering, disc boundaries, and shared titles")
  func identityRules() {
    let entries = [
      entry("later", albumID: " A ", track: 9, disc: 2),
      entry("earlier", albumID: "A", track: 1, disc: 1),
      entry("different", albumID: "B", track: 1, disc: 1),
      entry("unknown-1", albumID: nil), entry("unknown-2", albumID: nil),
    ]
    let groups = queueGroups(entries)
    #expect(groups.map(\.entryIDs) == [[entries[0].id, entries[1].id],
      [entries[2].id], [entries[3].id], [entries[4].id]])
    #expect(groups.first?.albumID == "A")
    #expect(groups.first?.entries.map(\.trackNumber) == [9, 1])
    #expect(groups.first?.showsDiscHeadings == true)
  }

  @Test("Empty inputs and singletons keep valid boundaries and unique scroll identities")
  func boundaries() {
    #expect(AlbumSequenceResolver.groups(albumIDs: []).isEmpty)
    #expect(queueGroups([]).isEmpty)
    #expect(playlistGroups([]).isEmpty)
    let singleton = entry("one", albumID: "A")
    #expect(queueGroups([singleton]).first?.id == singleton.id)
    #expect(AlbumSequenceResolver.groups(albumIDs: ["A"]).first?.isAlbumSequence == false)
    let separated = [singleton, entry("other", albumID: "B"), entry("one", albumID: "A")]
    #expect(Set(queueGroups(separated).map(\.id)).count == 3)
  }

  @Test("Repeated multidisc albums keep disc actions scoped to each visible section")
  func repeatedDiscs() throws {
    let entries = [1, 2, 1, 2].map { entry("song", albumID: "A", disc: $0) }
    let group = try #require(queueGroups(entries).first)
    #expect(group.discSections.map(\.entryIDs) == entries.map { [$0.id] })
    #expect(group.discSections.map(\.durationSeconds) == [60, 60, 60, 60])
  }

  @Test("Disc sections are contiguous, including repeated disc numbers")
  func contiguousDiscSections() throws {
    let entries = [1, 1, 2, 2, 1, 1].map { entry("song", albumID: "A", disc: $0) }
    let group = try #require(queueGroups(entries).first)
    #expect(group.discSections.map(\.range) == [0..<2, 2..<4, 4..<6])
    #expect(group.discSections[2].entryIDs == entries[4..<6].map(\.id))
    #expect(group.discSections[2].durationSeconds == 120)
  }

  private func entry(_ songID: String, albumID: String?, track: Int = 1, disc: Int = 1) -> QueueEntry {
    QueueEntry(sourceID: songID, url: URL(string: "https://example.test/audio")!, title: songID,
               artist: "Artist", album: "Same album title", albumID: albumID,
               trackNumber: track, discNumber: disc, durationSeconds: 60)
  }
}
