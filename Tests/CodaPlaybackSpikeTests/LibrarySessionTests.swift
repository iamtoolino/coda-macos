import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

/// What the session does with a server that answers.
@MainActor
@Suite("Library session")
struct LibrarySessionTests {
  @Test("BP-UI-5: Play Next goes after the current song, and to the end without one")
  func playNextPlaces() async {
    let session = await StubServer.connectedSession()
    let player = PlayerController(backend: TestPlaybackBackend())
    let songs = ["1", "2", "3", "4"].map { RemoteSong(id: $0, title: $0) }
    session.playNext(songs: [songs[0], songs[1]], in: player)
    #expect(player.queue.map(\.sourceID) == ["1", "2"])
    session.play(songs: [songs[0], songs[1]], with: player)
    session.playNext(songs: [songs[2], songs[3]], in: player)
    #expect(player.queue.map(\.sourceID) == ["1", "3", "4", "2"])
  }

  @Test("BP-UI-5: a favourite the server refuses goes back")
  func refusedFavourite() async {
    let session = await StubServer.connectedSession(["star": .refused, "unstar": .refused])
    let album = RemoteAlbum(id: "a", name: "A")
    await session.setFavourite(true, album: album)
    #expect(!session.isFavourite(album))
    #expect(session.actionFailure?.title == "Couldn't Save Favourite")
    let marked = RemoteAlbum(id: "b", name: "B", starred: "2026-12-01T00:00:00Z")
    await session.setFavourite(false, album: marked)
    #expect(session.isFavourite(marked))
  }

  @Test("BP-UI-5: a favourite's late answer leaves the next session's alone")
  func favouriteAcrossSessions() async {
    let held = StubServer.Held()
    let session = await StubServer.connectedSession(["star": .held(held), "unstar": .held(held)])
    let album = RemoteAlbum(id: "a", name: "A")
    let first = Task { await session.setFavourite(true, album: album) }
    await waitUntil { held.count == 1 }
    await session.logIn(
      server: session.configuration!.serverURL.absoluteString, username: "listener", password: "secret")
    #expect(!session.isUpdatingAlbums)
    let second = Task { await session.setFavourite(true, album: album) }
    await waitUntil { held.count == 2 }
    let changes = session.albumChanges
    held.answerFirst()
    await first.value
    #expect(session.isUpdatingAlbums)
    #expect(session.albumChanges == changes)
    held.answerFirst()
    await second.value
    #expect(!session.isUpdatingAlbums)
    #expect(session.isFavourite(album))
  }

  @Test("reading an album again takes what another app changed")
  func changesFromElsewhere() async throws {
    let session = await StubServer.connectedSession([
      "getAlbum": .fields(#""album":{"id":"a","name":"A","userRating":2,"song":[]}"#)
    ])
    let album = RemoteAlbum(id: "a", name: "A", userRating: 5)
    await session.setFavourite(true, album: album)
    await session.updateAlbumRating(4, forAlbumID: "a", fallback: 5)
    #expect(session.isFavourite(album))
    #expect(session.rating(for: album) == 4)
    _ = try await session.readAlbumPage(id: "a")
    #expect(!session.isFavourite(album))
    #expect(session.rating(for: album) == 2)
  }

  @Test("a page read before is there at once until it is forgotten")
  func rememberedAlbumPages() async throws {
    let session = await StubServer.connectedSession(["getAlbum": .fields(#""album":{"id":"a","name":"A"}"#)])
    #expect(session.cachedAlbumPage(id: "a") == nil)
    _ = try await session.readAlbumPage(id: "a")
    #expect(session.cachedAlbumMetadata(id: "a")?.name == "A")
    session.forgetAlbumPage(id: "a")
    #expect(session.cachedAlbumPage(id: "a") == nil)
  }

  @Test("BP-UI-2: an artist's page starts with what the list knew, then with what was read")
  func openedArtist() async throws {
    let session = await StubServer.connectedSession([
      "getArtist": .fields(#""artist":{"id":"a","name":"A","coverArt":"new","album":[]}"#)
    ])
    let navigation = LibraryNavigation()
    let known = try JSONDecoder().decode(RemoteArtist.self, from: Data(#"{"id":"a","name":"A","coverArt":"old"}"#.utf8))
    #expect(session.openedArtist(id: "a") == nil)
    session.open(known, in: navigation)
    #expect(navigation.path == [.artist("a")])
    #expect(session.openedArtist(id: "a")?.coverArt == "old")
    _ = try await session.readArtistPage(id: "a")
    #expect(session.openedArtist(id: "a")?.coverArt == "new")
  }
}

/// Songs of albums that are read first.
@MainActor
@Suite("Playing albums by name")
struct LibraryPlaybackTests {
  private let album = RemoteAlbum(id: "a", name: "A")
  private let answer = StubServer.Answer.fields(
    #""album":{"id":"a","name":"A","song":[{"id":"1","title":"1"},{"id":"2","title":"2"},{"id":"3","title":"3"}]}"#)

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
  }

  @Test("BP-AR-1: an unfinished album goes on from its saved song")
  func resumes() async {
    let session = await StubServer.connectedSession(["getAlbum": answer])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.resume(AlbumResumeItem(album: album, anchorSongID: "2", resumeSongID: "3", changed: ""), with: player)
    await waitUntil { !player.queue.isEmpty }
    #expect(player.queue.map(\.sourceID) == ["1", "2", "3"])
    #expect(player.currentIndex == 2)
  }

  @Test("BP-AR-1: an unfinished album whose saved song is gone leaves what plays alone")
  func resumesNothingWithoutItsSong() async {
    let session = await StubServer.connectedSession(["getAlbum": answer])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.play(songs: [RemoteSong(id: "now", title: "Now")], with: player)
    session.resume(AlbumResumeItem(album: album, anchorSongID: "1", resumeSongID: "gone", changed: ""), with: player)
    await waitUntil { session.cachedAlbumPage(id: "a") != nil }
    session.perform(.addToQueue, albums: [album], in: player)
    await waitUntil { player.queue.count > 1 }
    #expect(player.queue.map(\.sourceID) == ["now", "1", "2", "3"])
    #expect(player.currentIndex == 0)
    #expect(player.isPlaying)
  }

  @Test("something played while an album is read wins over it")
  func latestPlayWins() async {
    let session = await StubServer.connectedSession(["getAlbum": answer])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.perform(.play, albums: [album], in: player)
    session.play(songs: [RemoteSong(id: "now", title: "Now")], with: player)
    session.perform(.addToQueue, albums: [album], in: player)
    await waitUntil { player.queue.count > 1 }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(player.queue.map(\.sourceID) == ["now", "1", "2", "3"])
  }

  @Test("a queue put together meanwhile wins, also without the library")
  func replacedQueueWins() async {
    let session = await StubServer.connectedSession(["getAlbum": answer])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.perform(.play, albums: [album], in: player)
    player.replaceQueue([.remoteSong(RemoteSong(id: "now", title: "Now"), streamURL: URL(filePath: "/now"), cover: nil)])
    session.perform(.addToQueue, albums: [album], in: player)
    await waitUntil { player.queue.count > 1 }
    #expect(player.queue.map(\.sourceID) == ["now", "1", "2", "3"])
  }

  @Test("a playlist without songs leaves the queue alone")
  func emptyPlaylist() async {
    let session = await StubServer.connectedSession([
      "getAlbum": answer, "getPlaylist": .fields(#""playlist":{"id":"p","name":"P","songCount":0}"#),
    ])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.play(songs: [RemoteSong(id: "now", title: "Now")], with: player)
    session.perform(.play, playlistID: "p", in: player)
    await waitUntil { session.cachedPlaylist(id: "p") != nil }
    session.perform(.addToQueue, albums: [album], in: player)
    await waitUntil { player.queue.count > 1 }
    #expect(player.queue.map(\.sourceID) == ["now", "1", "2", "3"])
  }

  @Test("REQ-LIB-2: albums of others with a song by the artist are found, and only those")
  func appearances() async {
    let session = await StubServer.connectedSession([
      "search3": .fields(
        #""searchResult3":{"album":[{"id":"sampler","name":"Sampler"}],"song":[{"id":"1","title":"One","artist":"Me","artistId":"me","albumId":"sampler"},{"id":"2","title":"Me","artist":"Other","artistId":"other","albumId":"others"},{"id":"3","title":"Own","artist":"Me","artistId":"me","albumId":"own"}]}"#)
    ])
    let page = ArtistPage(artist: RemoteArtist(id: "me", name: "Me"), albums: [RemoteAlbum(id: "own", name: "Own")])
    #expect(await session.appearances(of: page).map(\.id) == ["sampler"])
    #expect(session.cachedAppearances(artistID: "me").map(\.id) == ["sampler"])
  }
}

/// A server that answers each endpoint with a fixed body. Each session has its own host, so tests can run together.
final class StubServer: URLProtocol, @unchecked Sendable {
  /// Answers "ok" when the test says so, the oldest request first.
  final class Held: Sendable {
    fileprivate let requests = Mutex<[@Sendable () -> Void]>([])
    var count: Int { requests.withLock { $0.count } }
    func answerFirst() { requests.withLock { $0.removeFirst() }() }
  }

  enum Answer: Sendable {
    case held(Held)
    case fields(String)
    case refused
    /// From the request's query.
    case reply(@Sendable ([String: String]) -> String)
  }

  private static let answers = Mutex<[String: [String: Answer]]>([:])

  /// Endpoints not named answer "ok" without content.
  @MainActor
  static func connectedSession(_ endpoints: [String: Answer] = [:]) async -> AppSession {
    let host = "stub-\(UUID().uuidString.lowercased()).local"
    answers.withLock { $0[host] = endpoints }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubServer.self]
    let session = AppSession(
      loadCredentials: false, urlSession: URLSession(configuration: configuration), saveLogin: { _ in })
    await session.logIn(server: "http://\(host)", username: "listener", password: "secret")
    #expect(session.hasEstablishedConnection)
    return session
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    guard let url = request.url, let host = url.host() else { return }
    let endpoint = url.deletingPathExtension().lastPathComponent
    let answer = Self.answers.withLock { $0[host]?[endpoint] }
    if case .held(let held) = answer {
      return held.requests.withLock { $0.append { self.send(#""status":"ok""#, to: url) } }
    }
    let content =
      switch answer {
      case .fields(let fields): #""status":"ok",\#(fields)"#
      case .reply(let fields):
        #""status":"ok",\#(fields(Self.query(of: url)))"#
      case .refused: #""status":"failed","error":{"code":50,"message":"Refused"}"#
      case .held, nil: #""status":"ok""#
      }
    send(content, to: url)
  }

  private func send(_ content: String, to url: URL) {
    let response = HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(#"{"subsonic-response":{"version":"1.16.1",\#(content)}}"#.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}

  private static func query(of url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
  }
}
