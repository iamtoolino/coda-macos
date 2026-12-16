import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Headings of Artists and Albums")
struct BrowserFactsTests {
  private static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
    return calendar
  }

  /// Thursday 2026-11-12, 15:00 in Zurich.
  private static var now: Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 15))!
  }

  private func titles(_ albums: [RemoteAlbum], _ kind: AlbumCollectionKind) -> [String] {
    BrowserFacts.albumSections(albums, kind: kind, now: Self.now, calendar: Self.calendar).map(\.title)
  }

  @Test("BP-UI-11: the gaps between the artists played last fill the width until one more fits")
  func artistRow() {
    for width in stride(from: CGFloat(232), through: 2_400, by: 8) {
      let row = ArtistCircleRow(width: width)
      #expect(CGFloat(row.count) * ArtistCircleRow.size + CGFloat(row.count - 1) * row.gap == width)
      #expect(row.gap >= ArtistCircleRow.smallestGap)
      #expect(CGFloat(row.count + 1) * (ArtistCircleRow.size + ArtistCircleRow.smallestGap) > width + ArtistCircleRow.smallestGap)
    }
    #expect(ArtistCircleRow(width: 200) == ArtistCircleRow(width: 104))
  }

  @Test("letters fold accents and special letters, everything else is #")
  func letters() {
    for (name, letter) in [
      ("Élan", "E"), ("Øresund", "O"), ("Ægis", "A"), ("Œuvre", "O"), ("ßeta", "S"), ("Þing", "T"), ("Łódź", "L"),
      ("2 Hours", "#"), ("東京", "#"), ("", "#"),
    ] { #expect(BrowserFacts.letter(name) == letter) }
  }

  @Test("leading articles are ignored and a server sort name wins")
  func articlesAndSortName() {
    #expect(BrowserFacts.titleKey(RemoteAlbum(id: "1", name: "The Velvet Orchard")) == "Velvet Orchard")
    #expect(BrowserFacts.titleKey(RemoteAlbum(id: "2", name: "Theremin Club")) == "Theremin Club")
    #expect(BrowserFacts.titleKey(RemoteAlbum(id: "3", name: "The")) == "The")
    #expect(BrowserFacts.titleKey(RemoteAlbum(id: "5", name: "The C", sortName: "Zed")) == "Zed")
  }

  @Test("REQ-LIB-5: albums stand under dates, years, stars or letters, in the server's order")
  func albumHeadings() {
    #expect(
      titles([2020, 2020, 1994, nil].enumerated().map { RemoteAlbum(id: "\($0.offset)", name: "A", year: $0.element) }, .recentReleases)
        == ["2020", "1994", "Undated"])
    #expect(
      titles([5, 5, 3].enumerated().map { RemoteAlbum(id: "\($0.offset)", name: "A", userRating: $0.element) }, .topRated)
        == ["★★★★★", "★★★"])
    #expect(titles([RemoteAlbum(id: "1", name: "A"), RemoteAlbum(id: "2", name: "B")], .favourites) == [""])
    #expect(titles(["The Alpha", "Ärger", "Beta"].map { RemoteAlbum(id: $0, name: $0) }, .alphabetical) == ["A", "B"])
  }

  @Test("REQ-LIB-5, BP-UI-11: dates stand under days, this week from Monday, this month, months and years")
  func dateHeadings() {
    func albums(_ dates: [String?], _ kind: AlbumCollectionKind) -> [String] {
      titles(
        dates.enumerated().map {
          RemoteAlbum(id: "\($0.offset)", name: "A", created: $0.element, played: $0.element)
        }, kind)
    }
    let dates = [
      "2026-11-13T09:00:00Z", "2026-11-11T23:00:00Z", "2026-11-11T22:59:59.5Z", "2026-11-10T23:00:00Z",
      "2026-11-10T22:59:59Z", "2026-11-08T23:00:00Z", "2026-11-08T22:59:59Z", "2026-11-01", "2026-10-31T22:59:59.123Z",
      "2026-01-02", "2025-12-31", "2019-05-05", "garbage", nil,
    ]
    let older = ["Earlier in November", "October", "January", "2025", "2019", "Unknown date"]
    #expect(albums(dates, .recentlyPlayed) == ["Today", "Yesterday", "This week"] + older)
    #expect(albums(dates, .recentlyAdded) == ["This week"] + older)
    // A week that began last month.
    let wednesday = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9))!
    let spanning = ["2026-11-30", "2026-11-29"].map { RemoteAlbum(id: $0, name: "A", created: $0) }
    #expect(
      BrowserFacts.albumSections(spanning, kind: .recentlyAdded, now: wednesday, calendar: Self.calendar).map(\.title)
        == ["This week", "November"])
  }

  private let artists = ["2Pac", "The Ataris", "Björk", "Beatles", "東京"].map { RemoteArtist(id: $0, name: $0) }

  @Test("REQ-LIB-5: artists stand under their letters, everything else last")
  func artistHeadings() {
    let sections = BrowserFacts.artistSections(artists)
    #expect(sections.map(\.title) == ["A", "B", "#"])
    #expect(sections[1].items.map(\.name) == ["Beatles", "Björk"])
    #expect(BrowserFacts.filtered(sections, by: " bjo").flatMap(\.items).map(\.name) == ["Björk"])
    #expect(BrowserFacts.filtered(sections, by: "xyz").isEmpty)
    #expect(BrowserFacts.typed("the a", in: sections)?.name == "The Ataris")
    #expect(BrowserFacts.typed("at", in: sections)?.name == "The Ataris")
    #expect(BrowserFacts.typed("bj", in: sections)?.name == "Björk")
    #expect(BrowserFacts.typed("zz", in: sections) == nil)
  }

  @Test("BP-UI-11: Space belongs to a name only within a second of its last letter")
  func typedNames() {
    let start = Date(timeIntervalSinceReferenceDate: 0)
    var typed = TypeSelect()
    func type(_ characters: String, after seconds: TimeInterval) -> Bool { typed.type(characters, at: start + seconds) }
    let taken = [type(" ", after: 0), type("p", after: 0), type("i", after: 0.9), type(" ", after: 1.8), type("f", after: 2.7)]
    #expect(taken == [false, true, true, true, true])
    #expect(typed.text == "pi f")
    let afterAPause = [type(" ", after: 3.8), type("b", after: 3.9), type("", after: 4)]
    #expect(afterAPause == [false, true, false])
    #expect(typed.text == "b")
  }

  @Test("the recent albums' artists, each once, also when two share a name, without compilations")
  func recentArtists() {
    let artists = [("artist-1", "Shared Name"), ("artist-2", "shared name"), ("artist-3", "Other"), ("va", "Various Artists")]
      .map { RemoteArtist(id: $0.0, name: $0.1) }
    let albums = [
      RemoteAlbum(id: "album-1", name: "Unlinked", artist: "SHARED NAME"),
      RemoteAlbum(id: "album-2", name: "Linked", artist: "Shared Name", artistId: "artist-2"),
      RemoteAlbum(id: "album-4", name: "Sampler", artist: "Various Artists", artistId: "va"),
      RemoteAlbum(id: "album-3", name: "Other", artist: "Other"),
      RemoteAlbum(id: "album-5", name: "Again", artist: "Other", artistId: "artist-3"),
    ]
    #expect(BrowserFacts.recentArtists(of: albums, in: artists).map(\.id) == ["artist-1", "artist-2", "artist-3"])
    #expect(BrowserFacts.recentArtists(of: albums, in: artists, limit: 1).map(\.id) == ["artist-1"])
  }

  @Test("album covers of 128 and more fill the width")
  func albumGrid() {
    for width in stride(from: CGFloat(552), through: 2_400, by: 8) {
      let layout = AlbumGridLayout(contentWidth: width)
      #expect(layout.cover >= 128)
      let used = CGFloat(layout.columns) * (layout.cover + AlbumGridLayout.gap) - AlbumGridLayout.gap
      #expect(used <= width && used > width - CGFloat(layout.columns))
    }
  }

  @Test("the first albums are heard of before the rest, and unrated ones don't belong to Top Rated")
  func allAlbums() async throws {
    let albums = (0..<130).map { #"{"id":"\#($0)","name":"A","userRating":\#($0 < 125 ? 3 : 0)}"# }.joined(separator: ",")
    let session = await StubServer.connectedSession(["getAlbumList2": .fields(#""albumList2":{"album":[\#(albums)]}"#)])
    let request = try #require(session.sessionRequestContext())
    var first: Int?
    let rated = try await request.client.allAlbums(.topRated, firstPage: { albums, _ in first = albums.count })
    #expect(rated.count == 125)
    #expect(first == 125)
  }

  @Test("REQ-LIB-5: the whole list is read in pages, and an album that moves to a later one counts once")
  func albumPages() async throws {
    let session = await StubServer.connectedSession([
      "getAlbumList2": .reply { query in
        let offset = Int(query["offset"] ?? "") ?? 0, size = Int(query["size"] ?? "") ?? 0
        // Each page starts with the last album of the one before.
        let albums = (offset..<min(offset + size, 700)).map { #"{"id":"\#($0 == offset ? max(0, $0 - 1) : $0)","name":"A"}"# }
        return #""albumList2":{"album":[\#(albums.joined(separator: ","))]}"#
      }
    ])
    let request = try #require(session.sessionRequestContext())
    var first: [Int] = []
    let albums = try await request.client.allAlbums(.alphabetical, firstPage: { albums, _ in first.append(albums.count) })
    #expect(first == [120])
    #expect(albums.count == 698)
    #expect(Set(albums.map(\.id)).count == 698)
    #expect(albums.last?.id == "699")
  }

  @Test("REQ-LIB-5: a server that ignores the offset ends the list instead of repeating it")
  func repeatedPages() async throws {
    let reads = Mutex(0)
    let session = await StubServer.connectedSession([
      "getAlbumList2": .reply { query in
        let size = reads.withLock { $0 += 1; return $0 } > 5 ? 0 : Int(query["size"] ?? "") ?? 0
        let albums = (0..<size).map { #"{"id":"\#($0)","name":"A"}"# }
        return #""albumList2":{"album":[\#(albums.joined(separator: ","))]}"#
      }
    ])
    let request = try #require(session.sessionRequestContext())
    #expect(try await request.client.allAlbums(.alphabetical).count == 500)
    #expect(reads.withLock { $0 } == 3)
  }

  @Test("the server's dates are read alike from several threads at once")
  func datesAtOnce() async throws {
    let expected = try #require(ServerDate.parse("2026-12-01T10:20:30Z"))
    let wrong = await withTaskGroup(of: Int.self) { group in
      for _ in 0..<8 {
        group.addTask { @concurrent in
          (0..<500).count { index in
            let value = index.isMultiple(of: 2) ? "2026-12-01T12:20:30+02:00" : "2026-12-01T10:20:30.000000001Z"
            guard let date = ServerDate.parse(value) else { return true }
            return abs(date.timeIntervalSince(expected)) > 0.001
          }
        }
      }
      var wrong = 0
      for await count in group { wrong += count }
      return wrong
    }
    #expect(wrong == 0)
  }

  @Test("REQ-LIB-7: only a newer scan counts as a change")
  func libraryChanges() async {
    let scans = Mutex(["10:00", "10:00", "11:00"])
    let session = await StubServer.connectedSession([
      "getScanStatus": .reply { _ in
        let time = scans.withLock { $0.removeFirst() }
        return #""scanStatus":{"scanning":false,"lastScan":"2026-11-12T\#(time):00Z"}"#
      }
    ])
    await session.checkForLibraryChanges()
    await session.checkForLibraryChanges()
    #expect(session.libraryChanges == 0)
    await session.checkForLibraryChanges()
    #expect(session.libraryChanges == 1)
  }

  @Test("BP-UI-11: a heading starts a new line of artists")
  func lines() {
    let sections = [
      BrowserSection(id: 0, title: "A", items: ["1", "2", "3"].map { RemoteArtist(id: $0, name: "A") }),
      BrowserSection(id: 1, title: "B", items: [RemoteArtist(id: "4", name: "B")]),
    ]
    let lines = BrowserFacts.lines(sections, columns: 2)
    #expect(lines.map(\.title) == ["A", nil, nil, "B", nil])
    #expect(lines.map { $0.items.map(\.id) } == [[], ["1", "2"], ["3"], [], ["4"]])
  }
}
