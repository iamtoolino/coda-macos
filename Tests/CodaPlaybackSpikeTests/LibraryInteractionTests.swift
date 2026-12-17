import AppKit
import AudioToolbox
import Combine
import Foundation
import SwiftUI
import Testing

@testable import CodaPlaybackSpike

@Suite("Library interactions")
@MainActor
struct LibraryInteractionTests {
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

  @Test("an older answer never replaces a newer one")
  func pageReadOrder() {
    let pages = SessionPages<Int>()
    let older = pages.nextRead(), newer = pages.nextRead()
    #expect(pages.remember(2, id: "a", read: newer))
    #expect(!pages.remember(1, id: "a", read: older))
    #expect(pages["a"] == 2)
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

  @Test("REQ-PLAT-2: Space types into an edited text and is left alone elsewhere")
  func spaceTypesIntoEditedText() {
    let textView = NSTextView()
    textView.string = "ab"
    textView.setSelectedRange(NSRange(location: 1, length: 0))
    #expect(TextFieldKeys.typeSpace(in: textView))
    #expect(textView.string == "a b")
    #expect(!TextFieldKeys.typeSpace(in: nil))
  }

  @Test("REQ-PLAT-2: Space is a list's only while the list itself has the keyboard, not a button in a row")
  func spaceInAListIsForTheListItself() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: List { Button("Play") {} }.listStyle(.sidebar))
    window.layoutIfNeeded()
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    let table = try #require(views(window.contentView!).first { $0 is NSTableView })
    window.makeFirstResponder(table)
    #expect(listHasKeyboard(in: window))
    // A focused button of a row is a view of its own inside the table.
    let inRow = NSTextView()
    table.addSubview(inRow)
    window.makeFirstResponder(inRow)
    #expect(!listHasKeyboard(in: window))
    window.makeFirstResponder(nil)
    #expect(!listHasKeyboard(in: window))
  }

  @Test("BP-DL-8: covers, rows, stars and the heart show their focus ring in a window that turns rings off")
  func focusRingComesBackInsideTheWindow() {
    final class Seen { var ring: [String: Bool] = [:] }
    struct Probe: View {
      @Environment(\.isFocusEffectEnabled) private var ring
      let name: String
      let seen: Seen
      var body: some View {
        seen.ring[name] = ring
        return Color.clear
      }
    }
    let seen = Seen()
    let view = NSHostingView(
      rootView: VStack {
        Probe(name: "other button", seen: seen)
        Probe(name: "cover", seen: seen).showsFocusRing()
      }.focusEffectDisabled())
    view.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
    view.layoutSubtreeIfNeeded()
    #expect(seen.ring == ["other button": false, "cover": true])
  }

  @Test("REQ-PLAT-2: Space goes to an input method that is composing")
  func spaceConfirmsComposedText() throws {
    final class TextView: NSTextView {
      var interpreted: [NSEvent] = []
      override func interpretKeyEvents(_ events: [NSEvent]) { interpreted += events }
    }
    let space = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
    let textView = TextView()
    textView.setMarkedText(
      "ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0))
    #expect(TextFieldKeys.typeSpace(in: textView, event: space))
    #expect(textView.interpreted == [space])
    #expect(textView.string == "ni")
  }

  @Test("BP-UI-5: Show Album and Show Artist need songs that all share one")
  func sharedByASelection() {
    #expect(["a", "a"].shared { $0 } == "a")
    #expect(["a", "b"].shared { $0 } == nil)
    #expect(["a", nil].shared { $0 } == nil)
    #expect([String?.none, nil].shared { $0 } == nil)
    #expect([String]().shared { $0 } == nil)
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
      LibraryQueueDragItem.song("song/1"),
      LibraryQueueDragItem.songs(["song/2", "song/3"]),
    ]
    let data = try JSONEncoder().encode(items)
    #expect(try JSONDecoder().decode([LibraryQueueDragItem].self, from: data) == items)
  }

  @Test("older library queue drag payloads remain decodable")
  func olderLibraryQueueDragPayloadsRemainDecodable() throws {
    let data = Data(#"{"kind":"album","id":"album/1"}"#.utf8)
    let item = try JSONDecoder().decode(LibraryQueueDragItem.self, from: data)

    #expect(item == .album("album/1"))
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
      #"{"id":"album","name":"Three Discs","discTitles":[{"disc":2,"title":"Live"},{"disc":3,"title":"Instrumentals"}]}"#
        .utf8
    )
    let album = try JSONDecoder().decode(RemoteAlbum.self, from: data)
    #expect(album.discTitles == [
      RemoteDiscTitle(disc: 2, title: "Live"),
      RemoteDiscTitle(disc: 3, title: "Instrumentals"),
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
  }
}
