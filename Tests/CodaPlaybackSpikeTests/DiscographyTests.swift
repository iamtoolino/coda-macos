import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Artist and playlist pages")
struct DiscographyTests {
  private let artist = RemoteArtist(id: "me", name: "Me")

  private func album(_ id: String, year: Int?, by artistID: String = "me", types: [String] = []) -> RemoteAlbum {
    var album = RemoteAlbum(id: id, name: id, artist: artistID, artistId: artistID, songCount: 10, year: year)
    album.releaseTypes = types
    return album
  }

  @Test("REQ-LIB-2: albums, short releases, compilations and appearances are apart, oldest or newest first")
  func sections() {
    let page = ArtistPage(
      artist: artist,
      albums: [
        album("B", year: 2010), album("A", year: 2000), album("Undated", year: nil), album("Single", year: 2005, types: ["Single"]),
        album("Best Of", year: 2015, types: ["Compilation"]), album("Guest", year: 2012, by: "other"),
      ])
    let appearance = album("Other's", year: 1990, by: "third")
    // A repeated album is listed once.
    let oldest = Discography(page, appearances: [appearance, album("A", year: 2000)])
    #expect(oldest.sections.map(\.kind) == [.albums, .epsAndSingles, .compilations, .appearsOn])
    #expect(oldest.sections.map { $0.albums.map(\.id) } == [["A", "B", "Undated"], ["Single"], ["Best Of"], ["Other's", "Guest"]])
    #expect(oldest.own.map(\.id) == ["A", "B", "Undated", "Single", "Best Of"])
    let newest = Discography(page, newestFirst: true)
    #expect(newest.sections.first?.albums.map(\.id) == ["B", "A", "Undated"])
  }

  @Test("REQ-LIB-3: Various Artists opens as the library's compilations")
  func variousArtists() {
    let page = ArtistPage(
      artist: RemoteArtist(id: "va", name: "Various Artists"),
      albums: [album("Sampler", year: 2001, by: "va"), album("Single", year: 2000, by: "va", types: ["Single"])])
    let discography = Discography(page)
    #expect(discography.sections.map(\.kind) == [.compilations])
    #expect(discography.own.map(\.id) == ["Single", "Sampler"])
  }

  @Test("who made an album or song goes by id, and by name only without one")
  func credits() {
    let namesake = RemoteArtistReference(id: "other", name: "Me")
    var byNamesake = RemoteSong(id: "1", title: "1", artist: "Me")
    #expect(byNamesake.isBy(artist))
    byNamesake.artists = [namesake]
    #expect(!byNamesake.isBy(artist))
    var album = RemoteAlbum(id: "a", name: "A", artist: "me")
    #expect(album.isRelease(of: artist))
    album.artistId = "other"
    #expect(!album.isRelease(of: artist))
    album.artists = [RemoteArtistReference(id: "me", name: "Me"), namesake]
    #expect(album.isRelease(of: artist))
  }

  @Test("the best rated albums come best first, and unrated ones are left out")
  func bestRated() {
    let ratings = ["A": 3, "B": 5, "C": 3]
    let albums = ["A", "None", "B", "C"].map { album($0, year: 2000) }
    #expect(ArtistFacts.bestRated(albums) { ratings[$0.id] }.map(\.id) == ["B", "A", "C"])
  }

  @Test("the artist's facts count songs and average the ratings")
  func artistFacts() {
    let albums = [album("A", year: 2000), album("B", year: 2001)]
    let facts = ArtistFacts.facts(albums) { ["A": 4, "B": 5][$0.id] }
    #expect(facts == [.init(label: "Songs", value: "20"), .init(label: "Rating", value: "★ 4.5")])
    #expect(ArtistFacts.facts([], rating: { _ in nil }).isEmpty)
  }

  @Test("the artist's facts survive absurd counts and ratings from the server")
  func absurdArtistFacts() throws {
    let json = #"{"id":"a","name":"A","songCount":9223372036854775807,"userRating":9223372036854775807}"#
    let album = try JSONDecoder().decode(RemoteAlbum.self, from: Data(json.utf8))
    #expect(ArtistFacts.facts([album, album], rating: \.userRating).map(\.label) == ["Songs", "Rating"])
    let plain = try JSONDecoder().decode(RemoteAlbum.self, from: Data(#"{"id":"a","name":"A"}"#.utf8))
    #expect(plain.songCount == nil && plain.userRating == nil)
  }

  @Test("the playlist's words name its size, its albums and who made it")
  func playlistFacts() {
    let songs = ["a", "a", "b"].enumerated().map {
      RemoteSong(id: "\($0.offset)", title: "Song", albumId: $0.element, duration: 600)
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let yesterday = now.addingTimeInterval(-86_400).ISO8601Format()
    let playlist = RemotePlaylist(id: "p", name: "P", changed: yesterday, owner: "Anna", entry: songs)
    #expect(PlaylistFacts.headerLine(playlist) == "3 songs · 30m · from 2 albums")
    #expect(PlaylistFacts.madeBy(playlist, now: now) == "Made by Anna · updated yesterday")
    #expect(PlaylistFacts.madeBy(RemotePlaylist(id: "p", name: "P")) == nil)
  }

  @Test("the playing row is the queue's place while it matches, else the song's first row")
  func playlistPlayingRow() {
    let songs = ["a", "b", "a"].map { RemoteSong(id: $0, title: $0) }
    let url = URL(string: "https://example.test/stream")!
    let queue = songs.map { QueueEntry.remoteSong($0, streamURL: url, cover: nil) }
    #expect(playlistPlayingIndex(songs, queue: queue, currentIndex: 2) == 2)
    #expect(playlistPlayingIndex(songs, queue: Array(queue.dropFirst()), currentIndex: 1) == 0)
    #expect(playlistPlayingIndex(songs, queue: queue, currentIndex: nil) == nil)
  }

  @Test("the picture follows the page's size within its limits")
  func layout() {
    let small = CGSize(width: 600, height: 400)
    let large = CGSize(width: 2_000, height: 1_400)
    #expect(DetailPageLayout(.album, size: small).coverSize == 208)
    #expect(DetailPageLayout(.album, size: large).coverSize == 400)
    #expect(DetailPageLayout(.artist, size: large).coverSize == 360)
    #expect(DetailPageLayout(.album, size: small).margin == 24)
  }
}
