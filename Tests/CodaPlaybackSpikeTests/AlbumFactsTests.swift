import Foundation
import Testing

@testable import CodaPlaybackSpike

struct AlbumFactsTests {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
  }()

  private func album(_ json: String) throws -> RemoteAlbum {
    try JSONDecoder().decode(RemoteAlbum.self, from: Data(#"{"id":"a","name":"Album","#.utf8) + Data((json + "}").utf8))
  }

  private func song(_ id: String, suffix: String? = "flac", depth: Int? = 16, rate: Int? = 44_100) -> RemoteSong {
    RemoteSong(id: id, title: id, suffix: suffix, bitDepth: depth, samplingRate: rate)
  }

  @Test("BP-UI-6: the line under the title names the kind, year, edition, songs and length it knows")
  func headerLine() throws {
    let full = try album(
      #""year":2021,"version":"Deluxe Edition","releaseTypes":["Album","Live"],"songCount":12,"duration":4271"#)
    #expect(AlbumFacts.headerLine(full) == "Live · 2021 · Deluxe Edition · 12 songs · 1h 11m")
    let bare = try album(#""version":"","releaseTypes":[],"songCount":1,"duration":20"#)
    #expect(AlbumFacts.headerLine(bare) == "1 song · 1m")
    #expect(ReleaseKind(try album(#""isCompilation":true"#)) == .compilation)
    #expect(ReleaseKind(try album(#""releaseTypes":["EP"]"#)) == .ep)
  }

  @Test("BP-UI-6: facts without a value are left out")
  func facts() throws {
    let now = try #require(LibraryRangeLabel.parseDate("2026-12-15T12:00:00+01:00"))
    let full = try album(
      #""played":"2026-12-12T20:00:00+01:00","created":"2023-11-02T08:00:00.123456789+01:00","recordLabels":[{"name":"Tonal"}],"genres":[{"name":"Ambient"},{"name":"Drone"}]"#
    )
    let facts = AlbumFacts.facts(AlbumPage(album: full, songs: [song("1"), song("2")]), now: now, calendar: calendar)
    #expect(facts.map(\.label) == ["Last Played", "Added", "Label", "Format"])
    #expect(facts.map(\.value) == ["3 days ago", "Nov 2023", "Tonal", "FLAC 16/44.1"])
    #expect(full.genreNames == ["Ambient", "Drone"])
    #expect(AlbumFacts.facts(AlbumPage(album: try album(#""genre":"Pop""#), songs: []), now: now).isEmpty)
  }

  @Test("BP-UI-6: the format shows only when all songs share it, with numbers only for lossless sound")
  func format() {
    #expect(AlbumFacts.format([song("1", depth: 24, rate: 96_000)]) == "FLAC 24/96")
    #expect(AlbumFacts.format([song("1", suffix: "mp3", depth: 0)]) == "MP3")
    #expect(AlbumFacts.format([song("1", suffix: "m4a")]) == "M4A")
    #expect(AlbumFacts.format([song("1"), song("2", depth: 24)]) == nil)
    #expect(AlbumFacts.format([song("1", suffix: nil)]) == nil)
  }

  @Test(
    "BP-UI-6: when the album was left, in words",
    arguments: [
      ("2026-12-15T01:00:00+01:00", "today"), ("2026-12-14T23:00:00+01:00", "yesterday"),
      ("2026-12-10T12:00:00+01:00", "5 days ago"), ("2026-12-07T12:00:00+01:00", "a week ago"),
      ("2026-11-25T12:00:00+01:00", "2 weeks ago"), ("2026-03-02T12:00:00+01:00", "in March"),
      ("2025-03-02T12:00:00+01:00", "in March 2025"), ("2027-01-01T12:00:00+01:00", "today"),
    ])
  func relative(date: String, words: String) throws {
    let now = try #require(LibraryRangeLabel.parseDate("2026-12-15T12:00:00+01:00"))
    let date = try #require(LibraryRangeLabel.parseDate(date))
    #expect(AlbumFacts.relative(date, now: now, calendar: calendar) == words)
  }

  @Test("BP-AR-1: the button resumes at the saved song, but not while the album is the current one")
  func primaryAction() throws {
    let album = try album(#""songCount":2"#)
    let page = AlbumPage(album: album, songs: [song("1"), song("2")])
    func item(_ songID: String) -> AlbumResumeItem {
      AlbumResumeItem(album: album, anchorSongID: "1", resumeSongID: songID, changed: "2026-12-12T20:00:00Z")
    }
    let point = try #require(AlbumResumePoint(item("2"), in: page))
    #expect(AlbumResumePoint(item("gone"), in: page) == nil)
    #expect(AlbumPrimaryAction(isCurrent: false, isPlaying: true, resumePoint: point).title == "Resume Song 2")
    #expect(AlbumPrimaryAction(isCurrent: false, isPlaying: true, resumePoint: nil) == .play)
    #expect(AlbumPrimaryAction(isCurrent: true, isPlaying: true, resumePoint: point) == .pause)
    #expect(AlbumPrimaryAction(isCurrent: true, isPlaying: false, resumePoint: point) == .continueQueue)
  }

  @Test("BP-UI-6: lengths round to the minute, at least one")
  func lengths() {
    #expect([0, 20, 89, 90, 3_570, 4_271].map(formatCollectionDuration) == ["", "1m", "1m", "2m", "1h 0m", "1h 11m"])
  }
}
