import Combine
import Foundation
import Synchronization
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Connection retry", .serialized)
struct ConnectionRetryTests {
  private func makeSession(saved: SavedLogins = SavedLogins(), login: StoredLogin? = nil) -> AppSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RetryServerProtocol.self]
    return AppSession(
      loadCredentials: login != nil, urlSession: URLSession(configuration: configuration),
      firstRetryDelay: .milliseconds(10), longestRetryDelay: .milliseconds(20),
      loadLogin: { login }, saveLogin: { login in saved.names.withLock { $0.append(login.username) } })
  }

  private func logIn(_ session: AppSession) async {
    await session.logIn(server: "http://music.local", username: "listener", password: "secret")
  }

  private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
  }

  @Test("REQ-SRV-5: an unreachable server is tried quietly until it answers, then the login is saved")
  func retriesUntilTheServerAnswers() async {
    RetryServerProtocol.reset(.unreachable)
    let saved = SavedLogins()
    let session = makeSession(saved: saved)
    await logIn(session)
    #expect(session.isRetryingConnection)

    var states: [ConnectionState] = []
    let watch = session.$connectionState.sink { states.append($0) }
    await waitUntil { RetryServerProtocol.requestCount >= 4 }
    #expect(RetryServerProtocol.requestCount >= 4)
    #expect(states.count == 1)
    #expect(saved.names.withLock { $0.isEmpty })

    RetryServerProtocol.answer = .proxyError
    let asked = RetryServerProtocol.requestCount
    await waitUntil { RetryServerProtocol.requestCount >= asked + 2 }
    #expect(session.isRetryingConnection)

    RetryServerProtocol.answer = .ok
    await waitUntil { session.hasEstablishedConnection }
    #expect(session.hasEstablishedConnection)
    #expect(!session.isRetryingConnection)
    #expect(saved.names.withLock { $0 } == ["listener"])
    watch.cancel()
  }

  @Test("BP-UI-14: only a saved login gets Can't Connect; Try Again and Edit Login lead on from it")
  func cantConnect() async {
    RetryServerProtocol.reset(.unreachable)
    let typed = makeSession()
    await logIn(typed)
    #expect(typed.isRetryingConnection)
    #expect(!typed.isRetryingSavedLogin)
    typed.stopRetryingConnection()

    let session = makeSession(
      login: StoredLogin(serverURL: "http://music.local", username: "listener", password: "secret"))
    #expect(session.isConnectingWithSavedLogin)
    await session.connect()
    #expect(!session.isRetryingSavedLogin, "already connecting")
    session.startAutomaticConnection()
    await waitUntil { session.isRetryingSavedLogin }
    #expect(session.isRetryingSavedLogin)

    await session.connect()
    #expect(session.isRetryingSavedLogin)
    session.stopRetryingConnection()
    #expect(!session.isRetryingSavedLogin)
    #expect(!session.isConnectingWithSavedLogin)
    #expect(session.configuration?.username == "listener")

    // Another login typed while one is saved stays in the form.
    let attempt = Task { await logIn(session) }
    await waitUntil { session.connectionState == .connecting }
    #expect(!session.isConnectingWithSavedLogin)
    await attempt.value
    #expect(session.isRetryingConnection)
    #expect(!session.isRetryingSavedLogin)
    session.stopRetryingConnection()
  }

  @Test("REQ-SRV-3: a new connection starts the library over")
  func connectionStartsTheLibraryOver() async {
    RetryServerProtocol.reset(.ok)
    let session = makeSession()
    let navigation = LibraryNavigation()
    navigation.follow(session)
    navigation.select(.albums)
    navigation.open(.album("album-1"))
    let before = navigation.rootToken
    await logIn(session)
    #expect(session.hasEstablishedConnection)
    #expect(navigation.path.isEmpty)
    #expect(navigation.rootToken != before)
    #expect(navigation.root == .albums)
  }

  @Test("REQ-SRV-3: signing out deletes the login also while it is being saved")
  func signOutDuringASave() async {
    RetryServerProtocol.reset(.ok)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RetryServerProtocol.self]
    let steps = Mutex<[String]>([])
    let mayFinish = DispatchSemaphore(value: 0)
    let session = AppSession(
      loadCredentials: false, urlSession: URLSession(configuration: configuration),
      saveLogin: { _ in
        steps.withLock { $0.append("saving") }
        mayFinish.wait()
        steps.withLock { $0.append("saved") }
      },
      deleteLogin: { steps.withLock { $0.append("deleted") } })
    let login = Task { await logIn(session) }
    await waitUntil { steps.withLock { $0 } == ["saving"] }
    let signOut = Task { await session.signOut() }
    await waitUntil { session.isSigningOut }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(steps.withLock { $0 } == ["saving"])
    mayFinish.signal()
    await login.value
    await signOut.value
    #expect(steps.withLock { $0 } == ["saving", "saved", "deleted"])
    #expect(!session.hasEstablishedConnection)
  }

  @Test("REQ-SRV-5: a refused login is not tried again")
  func refusalIsNotRetried() async {
    RetryServerProtocol.reset(.refused)
    let session = makeSession()
    await logIn(session)
    #expect(session.connectionState == .failed("Wrong username or password"))
    #expect(!session.isRetryingConnection)
    try? await Task.sleep(for: .milliseconds(80))
    #expect(RetryServerProtocol.requestCount == 1)
  }

  @Test("REQ-SRV-5: a login refused once the server answers ends the retries and says so")
  func refusalAfterRetryEndsTheRetries() async {
    RetryServerProtocol.reset(.unreachable)
    let session = makeSession()
    await logIn(session)
    RetryServerProtocol.answer = .refused
    await waitUntil { session.connectionState == .failed("Wrong username or password") }
    #expect(session.connectionState == .failed("Wrong username or password"))
    #expect(!session.isRetryingConnection)
    let asked = RetryServerProtocol.requestCount
    try? await Task.sleep(for: .milliseconds(80))
    #expect(RetryServerProtocol.requestCount == asked)
  }

  @Test("REQ-SRV-5: a server that answers with a bad certificate is not tried again")
  func badCertificateIsNotRetried() async {
    RetryServerProtocol.reset(.badCertificate)
    let session = makeSession()
    await logIn(session)
    #expect(!session.isRetryingConnection)
  }

  @Test("REQ-SRV-5: a window opened again leaves the retries and their unsaved login alone")
  func reopenedWindowKeepsTheRetries() async {
    RetryServerProtocol.reset(.unreachable)
    let saved = SavedLogins()
    let session = makeSession(saved: saved)
    await logIn(session)
    session.startAutomaticConnection()
    #expect(session.isRetryingConnection)
    RetryServerProtocol.answer = .ok
    await waitUntil { session.hasEstablishedConnection }
    #expect(saved.names.withLock { $0 } == ["listener"])
  }

  @Test("REQ-SRV-5: Reconnect tries the unsaved login at once and saves it")
  func reconnectKeepsTheUnsavedLogin() async {
    RetryServerProtocol.reset(.unreachable)
    let saved = SavedLogins()
    let session = makeSession(saved: saved)
    await logIn(session)
    RetryServerProtocol.answer = .ok
    await session.connect()
    #expect(session.hasEstablishedConnection)
    #expect(saved.names.withLock { $0 } == ["listener"])
  }

  @Test("REQ-SRV-5: a new login takes over from the retries")
  func newLoginTakesOver() async {
    RetryServerProtocol.reset(.unreachable)
    let saved = SavedLogins()
    let session = makeSession(saved: saved)
    await logIn(session)
    RetryServerProtocol.answer = .ok
    await session.logIn(server: "http://music.local", username: "other", password: "secret")
    try? await Task.sleep(for: .milliseconds(80))
    #expect(session.hasEstablishedConnection)
    #expect(saved.names.withLock { $0 } == ["other"])
  }

  @Test("REQ-SRV-5: editing the login stops the retries")
  func editingStopsTheRetries() async {
    RetryServerProtocol.reset(.unreachable)
    let session = makeSession()
    await logIn(session)
    session.stopRetryingConnection()
    RetryServerProtocol.answer = .ok
    try? await Task.sleep(for: .milliseconds(80))
    #expect(!session.hasEstablishedConnection)
    #expect(!session.isRetryingConnection)
  }
}

private final class SavedLogins: Sendable {
  let names = Mutex<[String]>([])
}

private final class RetryServerProtocol: URLProtocol, @unchecked Sendable {
  enum Answer { case unreachable, badCertificate, proxyError, refused, ok }

  private static let state = Mutex<(answer: Answer, requests: Int)>((.unreachable, 0))
  static var answer: Answer {
    get { state.withLock { $0.answer } }
    set { state.withLock { $0.answer = newValue } }
  }
  static var requestCount: Int { state.withLock { $0.requests } }
  static func reset(_ answer: Answer) { state.withLock { $0 = (answer, 0) } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let answer = Self.state.withLock { state in
      state.requests += 1
      return state.answer
    }
    let (status, body) =
      switch answer {
      case .unreachable, .badCertificate: (0, "")
      case .proxyError: (502, "")
      case .refused:
        (200, #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}"#)
      case .ok: (200, #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)
      }
    guard status != 0, let url = request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: status, httpVersion: nil,
        headerFields: ["Content-Type": "application/json"])
    else {
      client?.urlProtocol(self, didFailWithError: URLError(
        answer == .badCertificate ? .serverCertificateUntrusted : .cannotConnectToHost))
      return
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
