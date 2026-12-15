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
    let session = await StubServer.connectedSession(["star": .refused])
    let album = RemoteAlbum(id: "a", name: "A")
    await session.setFavourite(true, album: album)
    #expect(!session.isFavourite(album))
    #expect(session.albumUpdateFailure != nil)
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
}

/// A server that answers each endpoint with a fixed body. Each session has its own host, so tests can run together.
final class StubServer: URLProtocol, @unchecked Sendable {
  enum Answer: Sendable {
    case fields(String)
    case refused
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
    let content =
      switch Self.answers.withLock({ $0[host]?[endpoint] }) {
      case .fields(let fields): #""status":"ok",\#(fields)"#
      case .refused: #""status":"failed","error":{"code":50,"message":"Refused"}"#
      case nil: #""status":"ok""#
      }
    let response = HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(#"{"subsonic-response":{"version":"1.16.1",\#(content)}}"#.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
