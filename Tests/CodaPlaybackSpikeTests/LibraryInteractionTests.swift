import AppKit
import AudioToolbox
import Combine
import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Library interactions")
@MainActor
struct LibraryInteractionTests {
  @Test("recent artists tolerate artists that share a name")
  func recentArtistsTolerateArtistsThatShareAName() {
    let first = RemoteArtist(id: "artist-1", name: "Shared Name")
    let second = RemoteArtist(id: "artist-2", name: "shared name")
    let other = RemoteArtist(id: "artist-3", name: "Other")
    let albums = [
      RemoteAlbum(id: "album-1", name: "Unlinked", artist: "SHARED NAME"),
      RemoteAlbum(id: "album-2", name: "Linked", artist: "Shared Name", artistId: "artist-2"),
      RemoteAlbum(id: "album-3", name: "Other", artist: "Other"),
    ]

    let result = recentArtists(newestAlbums: albums, artists: [first, second, other])

    #expect(result.map(\.id) == ["artist-1", "artist-2", "artist-3"])
  }

  @Test("pages read before are there at once, each until it is forgotten")
  func rememberedAlbumPages() async {
    let session = AppSession(loadCredentials: false)
    let first = RemoteAlbum(id: "album-1", name: "First")
    let second = RemoteAlbum(id: "album-2", name: "Second")
    session.rememberAlbumPage(AlbumPage(album: first, songs: []))
    session.rememberAlbumPage(AlbumPage(album: second, songs: []))

    #expect(await session.albumMetadata(id: "album-1") == first)
    session.forgetAlbumPage(id: "album-1")
    #expect(session.cachedAlbumMetadata(id: "album-1") == nil)
    #expect(session.cachedAlbumMetadata(id: "album-2") == second)
    // Without a connected session an uncached album cannot be fetched.
    #expect(await session.albumMetadata(id: "album-1") == nil)
  }

  @Test("readers of one page share its request, and one forgotten while loading is not remembered")
  func sharedPageRequests() async {
    let pages = SessionPages<Int>()
    let gate = AsyncStream<Void>.makeStream()
    var reads = 0
    var answers: [Int?] = []
    let readers = (0..<2).map { _ in
      Task { @MainActor in
        answers.append(
          await pages.page("a") {
            await MainActor.run { reads += 1 }
            for await _ in gate.stream { break }
            return 7
          })
      }
    }
    while reads == 0 { await Task.yield() }
    pages.forget("a")
    gate.continuation.yield()
    for reader in readers { await reader.value }
    #expect(answers == [7, 7])
    #expect(pages["a"] == nil)
    #expect(reads == 1)
  }

  @Test("album rating updates are globally serialized")
  func albumRatingUpdatesAreGloballySerialized() throws {
    let session = AppSession(loadCredentials: false)
    let staleRequest = SessionRequestContext(
      client: NavidromeClient(
        configuration: try NavidromeConfiguration(
          server: "https://music.example.test",
          username: "listener",
          password: "secret"
        )),
      sessionID: UUID()
    )

    #expect(!session.isUpdatingAlbumRating)
    #expect(session.beginAlbumRatingUpdate())
    #expect(session.isUpdatingAlbumRating)
    #expect(!session.beginAlbumRatingUpdate())

    session.finishAlbumRatingUpdate(for: staleRequest)
    #expect(session.isUpdatingAlbumRating)

    session.finishAlbumRatingUpdate()

    #expect(!session.isUpdatingAlbumRating)
    #expect(session.beginAlbumRatingUpdate())
    session.finishAlbumRatingUpdate()
  }

  @Test("album collection sort options")
  func albumCollectionSortOptions() {
    #expect(AlbumCollectionKind.allCases == [
      .recentlyAdded,
      .recentReleases,
      .topRated,
      .mostPlayed,
      .recentlyPlayed,
      .alphabetical,
    ])
    #expect(AlbumCollectionKind.mostPlayed.apiValue == "frequent")
  }

  @Test("REQ-PLAT-2: Space types into an edited text and is left alone elsewhere")
  func spaceTypesIntoEditedText() {
    let textView = NSTextView()
    textView.string = "ab"
    textView.setSelectedRange(NSRange(location: 1, length: 0))
    #expect(TextFieldKeys.typeSpace(in: textView))
    #expect(textView.string == "a b")
    #expect(!TextFieldKeys.typeSpace(in: nil))
  }

  @Test("album pages accept a trustworthy server total")
  func albumPageAcceptsTrustworthyServerTotal() {
    #expect(
      resolvedAlbumTotalCount(
        headerValue: " 1250 ",
        offset: 100,
        returnedCount: 100,
        requestedSize: 100
      ) == 1_250
    )
  }

  @Test("album pages infer their total from a short final page")
  func albumPageInfersTotalFromShortPage() {
    #expect(
      resolvedAlbumTotalCount(
        headerValue: nil,
        offset: 300,
        returnedCount: 42,
        requestedSize: 100
      ) == 342
    )
  }

  @Test("album pages reject missing and inconsistent totals")
  func albumPageRejectsUntrustworthyTotals() {
    #expect(
      resolvedAlbumTotalCount(
        headerValue: nil,
        offset: 0,
        returnedCount: 100,
        requestedSize: 100
      ) == nil
    )
    #expect(
      resolvedAlbumTotalCount(
        headerValue: "150",
        offset: 100,
        returnedCount: 100,
        requestedSize: 100
      ) == nil
    )
    #expect(
      resolvedAlbumTotalCount(
        headerValue: "not-a-number",
        offset: 0,
        returnedCount: 100,
        requestedSize: 100
      ) == nil
    )
  }

  @Test("library queue drag payload round trip")
  func libraryQueueDragPayloadRoundTrip() throws {
    let items = [
      LibraryQueueDragItem.artist("artist/1"),
      LibraryQueueDragItem.album("album/1"),
      LibraryQueueDragItem.albumDisc("album/1", discNumber: 3),
      LibraryQueueDragItem.playlist("playlist/1"),
      LibraryQueueDragItem.song(
        "song/1",
        canonicalAlbumArtworkID: "al-album-1_version"
      ),
      LibraryQueueDragItem.songs(
        ["song/2", "song/3"],
        canonicalAlbumArtworkID: "al-album-1_version"
      ),
    ]
    let data = try JSONEncoder().encode(items)
    #expect(try JSONDecoder().decode([LibraryQueueDragItem].self, from: data) == items)
  }

  @Test("older library queue drag payloads remain decodable")
  func olderLibraryQueueDragPayloadsRemainDecodable() throws {
    let data = Data(#"{"kind":"album","id":"album/1"}"#.utf8)
    let item = try JSONDecoder().decode(LibraryQueueDragItem.self, from: data)

    #expect(item == .album("album/1"))
    #expect(item.canonicalAlbumArtworkID == nil)
  }

  @Test("unified queue drop payload round trip")
  func unifiedQueueDropPayloadRoundTrip() throws {
    let items = [
      QueueDropItem.library(.album("album/1")),
      QueueDropItem.reorder([UUID(), UUID()]),
    ]
    let data = try JSONEncoder().encode(items)
    #expect(try JSONDecoder().decode([QueueDropItem].self, from: data) == items)
  }

  @Test("track selection follows macOS modifier semantics")
  func trackSelectionFollowsMacosModifierSemantics() {
    let ids = ["one", "two", "three", "four", "five"]
    let plain = updatedQueueSelection(
      current: [], anchorIDs: [], clickedIDs: ["two"], ordered: ids, modifiers: [])
    let shifted = updatedQueueSelection(
      current: plain.ids,
      anchorIDs: plain.anchorIDs,
      clickedIDs: ["four"],
      ordered: ids,
      modifiers: [.shift]
    )
    let extended = updatedQueueSelection(
      current: shifted.ids,
      anchorIDs: shifted.anchorIDs,
      clickedIDs: ["five"],
      ordered: ids,
      modifiers: [.command, .shift]
    )
    let toggled = updatedQueueSelection(
      current: extended.ids,
      anchorIDs: extended.anchorIDs,
      clickedIDs: ["three"],
      ordered: ids,
      modifiers: [.command]
    )
    let shiftedWithoutAnchor = updatedQueueSelection(
      current: [], anchorIDs: [], clickedIDs: ["four"], ordered: ids, modifiers: [.shift])

    #expect(plain.ids == ["two"])
    #expect(shifted.ids == ["two", "three", "four"])
    #expect(shifted.anchorIDs == ["two"])
    #expect(extended.ids == ["two", "three", "four", "five"])
    #expect(toggled.ids == ["two", "four", "five"])
    #expect(toggled.anchorIDs == ["three"])
    #expect(shiftedWithoutAnchor.ids == ["four"])
    #expect(shiftedWithoutAnchor.anchorIDs == ["four"])
  }

  @Test("collection selection follows macOS modifier semantics")
  func queueCollectionSelectionFollowsMacosModifierSemantics() {
    let ordered = ["a1", "a2", "b1", "b2", "c1", "c2"]
    let albumA = ["a1", "a2"]
    let albumB = ["b1", "b2"]
    let albumC = ["c1", "c2"]

    let plain = updatedQueueSelection(
      current: [], anchorIDs: [], clickedIDs: albumB, ordered: ordered, modifiers: [])
    let extended = updatedQueueSelection(
      current: plain.ids, anchorIDs: plain.anchorIDs, clickedIDs: albumC,
      ordered: ordered, modifiers: [.command])
    let toggled = updatedQueueSelection(
      current: extended.ids, anchorIDs: extended.anchorIDs, clickedIDs: albumB,
      ordered: ordered, modifiers: [.command])
    let ranged = updatedQueueSelection(
      current: albumC, anchorIDs: albumC, clickedIDs: albumA,
      ordered: ordered, modifiers: [.shift])
    let additiveRange = updatedQueueSelection(
      current: albumA, anchorIDs: albumB, clickedIDs: albumC,
      ordered: ordered, modifiers: [.command, .shift])

    #expect(plain.ids == albumB)
    #expect(plain.anchorIDs == albumB)
    #expect(extended.ids == albumB + albumC)
    #expect(toggled.ids == albumC)
    #expect(ranged.ids == ordered)
    #expect(additiveRange.ids == ordered)
    #expect(queueSelectionContainsAll(ordered, collection: albumA))
    #expect(queueSelectionContainsAll(ordered, collection: albumB))
    #expect(!queueSelectionContainsAll(albumA, collection: albumB))
  }

  @Test("queue reorder keeps one authoritative insertion result")
  func queueReorderKeepsOneAuthoritativeInsertionResult() {
    let ids = [UUID(), UUID(), UUID(), UUID()]
    #expect(
      reorderedQueueIDs(ids, moving: [ids[1]], before: nil)
        == [ids[0], ids[2], ids[3], ids[1]])
    #expect(reorderedQueueIDs(ids, moving: [ids[0], ids[1]], before: ids[2]) == nil)
    #expect(
      reorderedQueueIDs(ids, moving: [ids[2], ids[3]], before: ids[0])
        == [ids[2], ids[3], ids[0], ids[1]])
    #expect(
      reorderedQueueIDs(ids, moving: [ids[2], ids[3]], before: ids[1])
        == [ids[0], ids[2], ids[3], ids[1]])
  }

  @Test("missing album IDs stay separate despite matching titles and artists")
  func missingAlbumIDsStaySeparate() {
    let first = QueueEntry(
      sourceID: "first", url: URL(string: "https://example.test/first")!,
      title: "First", artist: "Artist A", album: "Album A", albumID: "")
    let second = QueueEntry(
      sourceID: "second", url: URL(string: "https://example.test/second")!,
      title: "Second", artist: "Artist A", album: "Album A", albumID: "  ")
    let other = QueueEntry(
      sourceID: "other", url: URL(string: "https://example.test/other")!,
      title: "Other", artist: "Artist B", album: "Album B", albumID: "")

    #expect(queueGroups([first, second, other]).map(\.entryIDs)
      == [[first.id], [second.id], [other.id]])
  }

  @Test("album chronology uses full release date")
  func albumChronologyUsesFullReleaseDate() {
    let later = RemoteAlbum(
      id: "later", name: "Later",
      originalReleaseDate: ItemDate(year: 2024, month: 11, day: 2))
    let earlier = RemoteAlbum(
      id: "earlier", name: "Earlier",
      originalReleaseDate: ItemDate(year: 2024, month: 2, day: 12))

    #expect(
      [later, earlier].sorted { $0.chronologicalReleaseKey < $1.chronologicalReleaseKey }
        .map(\.id) == ["earlier", "later"])
  }

  @Test("OpenSubsonic disc titles decode")
  func opensubsonicDiscTitlesDecode() throws {
    let data = Data(
      #"{"id":"album","name":"Three Discs","discTitles":[{"disc":2,"title":"Live"},{"disc":3,"title":"Instrumentals","coverArt":"disc-3"}]}"#
        .utf8
    )
    let album = try JSONDecoder().decode(RemoteAlbum.self, from: data)
    #expect(album.discTitles == [
      RemoteDiscTitle(disc: 2, title: "Live"),
      RemoteDiscTitle(disc: 3, title: "Instrumentals", coverArt: "disc-3"),
    ])
  }

  @Test("unlimited disc sections use local numbering and runtimes")
  func unlimitedDiscSectionsUseLocalNumberingAndRuntimes() {
    let album = RemoteAlbum(
      id: "album", name: "Three Discs",
      discTitles: [RemoteDiscTitle(disc: 3, title: "Bonus")])
    let songs = [
      RemoteSong(id: "1", title: "One", track: 1, discNumber: 1, duration: 60),
      RemoteSong(id: "2", title: "Two", track: 1, discNumber: 2, duration: 120),
      RemoteSong(
        id: "3", title: "Three", track: 1, discNumber: 3,
        discSubtitle: "Bonus", duration: 180),
    ]
    let page = AlbumPage(album: album, songs: songs)
    let queueEntries = songs.map { song in
      QueueEntry(
        sourceID: song.id,
        url: URL(string: "https://example.test/\(song.id)")!,
        title: song.title,
        albumID: album.id,
        trackNumber: song.track,
        discNumber: song.discNumber,
        discSubtitle: song.discSubtitle,
        durationSeconds: song.duration ?? 0
      )
    }
    let queueGroup = queueGroups(queueEntries)[0]

    #expect(page.showsDiscHeadings)
    #expect(page.discSections.map(\.number) == [1, 2, 3])
    #expect(page.discSections.map(\.durationSeconds) == [60, 120, 180])
    #expect(page.discSections.last?.subtitle == "Bonus")
    #expect(queueGroup.showsDiscHeadings)
    #expect(queueGroup.discSections.last?.subtitle == "Bonus")
    #expect(queueGroup.discSections.last?.durationSeconds == 180)
    #expect(trackLabel(queueEntries[2]) == "1")
  }
}
