import Foundation
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Home")
struct HomeTests {
  @Test("covers fill the width, with the gaps as they are")
  func layout() {
    for width in stride(from: CGFloat(552), through: 2_400, by: 8) {
      let layout = HomeLayout(contentWidth: width)
      let wall = CGFloat(layout.wallColumns) * (layout.wallTile + HomeLayout.wallGap) - HomeLayout.wallGap
      #expect((76...104).contains(layout.wallTile))
      #expect(layout.heroSize + HomeLayout.heroToWall + wall <= width)
      #expect(layout.heroSize == 24 + 12 + 2 * layout.wallTile + HomeLayout.wallGap)
      #expect((110...160).contains(layout.shelfCover))
      #expect(CGFloat(layout.shelfColumns) * (layout.shelfCover + HomeLayout.shelfGap) - HomeLayout.shelfGap <= width)
      #expect((70...104).contains(layout.favouriteCover))
    }
    #expect(HomeLayout(contentWidth: 552).wallColumns == 3)
    #expect(HomeLayout(contentWidth: 552).playlistColumns == 1)
    #expect(HomeLayout(contentWidth: 1_200).wallColumns == 10)
  }

  @Test("the readout names the album, its last play and the song it waits at")
  func readout() throws {
    let songs = (1...8).map { RemoteSong(id: "\($0)", title: "\($0)") }
    var album = RemoteAlbum(id: "a", name: "Sunset Mission", artist: "Bohren", songCount: 8, year: 2000)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    album.played = now.ISO8601Format()
    let item = AlbumResumeItem(album: album, anchorSongID: "1", resumeSongID: "2", changed: "")
    let point = try #require(AlbumResumePoint(item, in: AlbumPage(album: album, songs: songs)))
    #expect(HomeFacts.readout(album, place: .init(item: item, point: point), now: now) == "Sunset Mission · today · 2/8")
    #expect(HomeFacts.readout(album, place: nil, now: now) == "Sunset Mission · today")
    #expect(HomeFacts.favouriteReadout(album) == "Sunset Mission · Bohren · 2000")
    #expect(
      HomeFacts.spokenReadout(album, place: .init(item: item, point: point), now: now) == "Played today, Song 2 of 8")
  }

  @Test("REQ-LIB-9: a favourite loses its mark at once, and gets it back when another app sets it")
  func favourites() async throws {
    let session = await StubServer.connectedSession([
      "getAlbumList2": .fields(
        #""albumList2":{"album":[{"id":"b","name":"B","starred":"2026-12-02T00:00:00Z"},{"id":"a","name":"A","starred":"2026-12-01T00:00:00Z"}]}"#)
    ])
    let request = try #require(session.sessionRequestContext())
    let albums = try await request.client.albums(.favourites, size: 48)
    #expect(albums.filter(session.isFavourite).map(\.id) == ["b", "a"])
    await session.setFavourite(false, album: albums[0])
    #expect(albums.filter(session.isFavourite).map(\.id) == ["a"])
    session.takeMarks(of: albums, since: session.albumChanges)
    #expect(albums.filter(session.isFavourite).map(\.id) == ["b", "a"])
    #expect(!session.favourite(nil).wrappedValue)
  }

  @Test("REQ-LIB-6: an unfinished album's place is known once its songs are")
  func places() async {
    let session = await StubServer.connectedSession([
      "getBookmarks": .fields(
        #""bookmarks":{"bookmark":[{"position":0,"changed":"2026-01-01T00:00:00Z","comment":"{\"protocol\":\"album-resume-bookmark\",\"protocolVersion\":1,\"resumeSongId\":\"2\"}","entry":{"id":"1","title":"1","album":"A","albumId":"a"}}]}"#),
      "getAlbum": .fields(#""album":{"id":"a","name":"A","song":[{"id":"1","title":"1"},{"id":"2","title":"2"}]}"#),
    ])
    let coordinator = AlbumResumeCoordinator(
      session: session, player: PlayerController(backend: TestPlaybackBackend()))
    await coordinator.refresh()
    for _ in 0..<300 where coordinator.places.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
    #expect(coordinator.places["a"]?.point.index == 1)
    #expect(coordinator.places["a"]?.point.progress == 0.5)
  }
}
