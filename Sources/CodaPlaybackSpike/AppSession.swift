import Combine
import Foundation

enum ConnectionState: Equatable, Sendable {
  case disconnected
  case connecting
  case connected(String)
  case failed(String)
}

enum ArtworkPurpose: Int, CaseIterable, Sendable {
  /// Covers in rows, and the one a cover's colours and backdrop are made from.
  case small = 192
  case standard = 472
  /// A detail page's cover.
  case hero = 960
  case nowPlaying = 1_440
}

/// What couldn't be done, with a way to try it again (BP-UI-14).
struct ActionFailure {
  let title: String
  let message: String
  let retry: @MainActor () -> Void
}

struct SessionRequestContext: Sendable {
  let client: NavidromeClient
  let sessionID: UUID
}

@MainActor
final class AppSession: ObservableObject {
  @Published private(set) var client: NavidromeClient?
  @Published private(set) var configuration: NavidromeConfiguration?
  @Published private(set) var activeSessionID: UUID?
  @Published private(set) var connectionState: ConnectionState = .disconnected
  @Published private(set) var serverDetails: ServerDetails?
  @Published private(set) var handledPlayQueueIdentity: String?
  @Published private var albumRatingOverrides: [String: Int] = [:]
  @Published private(set) var isUpdatingAlbumRating = false
  @Published private var albumFavouriteOverrides: [String: Bool] = [:]
  private var favouriteUpdates: Set<String> = []
  /// Counts the starts and ends of rating and favourite updates: a page read across one may hold the old value.
  @Published private(set) var albumChanges = 0
  @Published private(set) var actionFailure: ActionFailure?
  @Published private(set) var isSigningOut = false
  /// Counts playlists saved from the queue, so Home reads its Playlists again after each (REQ-QUEUE-1).
  @Published private(set) var savedPlaylistCount = 0
  /// Counts the albums and playlists asked to play, whose songs are read first (`LibraryPlayback`).
  var playRequests = 0
  var lastAddition: Task<Void, Never>?

  private var artworkURLs: [String: URL] = [:]
  private let albumPages = SessionPages<AlbumPage>()
  private let artistPages = SessionPages<ArtistPage>()
  /// As Home last read them.
  var homeLists = HomeLists()
  var artistLists = ArtistLists()
  var albumList: AlbumList?
  private var lastScan: String?
  /// Counts the scans that may have changed the library, for the pages to read again.
  @Published private(set) var libraryChanges = 0
  private let playlistPages = SessionPages<RemotePlaylist>()
  private let appearances = SessionPages<[RemoteAlbum]>()
  /// Albums and artists as a list showed them when they were opened, for a page's first frame.
  private var openedAlbums: [String: RemoteAlbum] = [:]
  private var openedArtists: [String: RemoteArtist] = [:]
  private var automaticConnectionTask: Task<Void, Never>?
  /// Whether Coda keeps asking an unreachable server until it answers (REQ-SRV-5).
  @Published private(set) var isRetryingConnection = false
  private var retryTask: Task<Void, Never>?
  /// The login being retried when it is not saved yet.
  private var retriedLogin: StoredLogin?
  private let firstRetryDelay: Duration
  private let longestRetryDelay: Duration
  private let urlSession: URLSession
  private let loadLogin: @Sendable () throws -> StoredLogin?
  private let saveLogin: @Sendable (StoredLogin) throws -> Void
  private let deleteLogin: @Sendable () throws -> Void
  private let loginStore = DispatchQueue(label: "io.github.iamtoolino.coda.login-store", qos: .userInitiated)
  private var connectionAttemptID: UUID?
  private var ratingUpdateSessionID: UUID?

  var hasEstablishedConnection: Bool {
    client != nil && activeSessionID != nil
  }

  /// The login comes from the Keychain, not from the fields.
  @Published private var usesSavedLogin = false

  var isConnectingWithSavedLogin: Bool { usesSavedLogin && connectionState == .connecting }
  var isRetryingSavedLogin: Bool { usesSavedLogin && isRetryingConnection }

  init(
    loadCredentials: Bool = true,
    urlSession: URLSession = CodaURLSessions.api,
    firstRetryDelay: Duration = .seconds(2),
    longestRetryDelay: Duration = .seconds(60),
    loadLogin: @escaping @Sendable () throws -> StoredLogin? = { try CredentialStore.load() },
    saveLogin: @escaping @Sendable (StoredLogin) throws -> Void = { try CredentialStore.save($0) },
    deleteLogin: @escaping @Sendable () throws -> Void = { try CredentialStore.delete() }
  ) {
    self.urlSession = urlSession
    self.firstRetryDelay = firstRetryDelay
    self.longestRetryDelay = longestRetryDelay
    self.loadLogin = loadLogin
    self.saveLogin = saveLogin
    self.deleteLogin = deleteLogin
    guard loadCredentials else { return }
    do {
      guard let login = try loadLogin() else { return }
      let configuration = try login.configuration
      self.configuration = configuration
      client = NavidromeClient(configuration: configuration, session: urlSession)
      usesSavedLogin = true
      connectionState = .connecting
    } catch {
      connectionState = .failed(error.localizedDescription)
    }
  }

  /// Connects with the saved login at launch. A window opened again later leaves the connection as it is.
  func startAutomaticConnection() {
    guard isConnectingWithSavedLogin, activeSessionID == nil, client != nil, automaticConnectionTask == nil,
      !isSigningOut, let configuration
    else { return }
    automaticConnectionTask = Task { @MainActor [weak self] in
      guard let self else { return }
      var lastError: Error?
      for attempt in 0..<3 {
        guard !Task.isCancelled else { break }
        do {
          try await self.establishConnection(
            configuration: configuration,
            preservingExistingClient: true
          )
          lastError = nil
          break
        } catch {
          lastError = error
          guard Self.serverIsUnreachable(error) else { break }
        }
        guard attempt < 2 else { break }
        try? await Task.sleep(for: .milliseconds(500 * (attempt + 1)))
      }
      if let lastError, !Task.isCancelled {
        self.handleConnectionFailure(lastError, configuration: configuration)
      }
      self.automaticConnectionTask = nil
    }
  }

  func connect() async {
    guard connectionState != .connecting, !isSigningOut else { return }
    let loginToStore = retriedLogin
    stopRetryingConnection()
    let attemptID = UUID()
    connectionAttemptID = attemptID
    usesSavedLogin = loginToStore == nil
    connectionState = .connecting
    do {
      var login = loginToStore
      if login == nil { login = try await loadStoredLogin() }
      guard let login else {
        guard attemptID == connectionAttemptID else { return }
        resetConnectionState(to: .disconnected)
        return
      }
      guard attemptID == connectionAttemptID else { return }
      try await establishConnection(
        configuration: login.configuration, loginToStore: loginToStore, attemptID: attemptID)
    } catch is CancellationError {
      return
    } catch {
      guard attemptID == connectionAttemptID else { return }
      handleConnectionFailure(error, configuration: configuration, loginToStore: loginToStore)
    }
  }

  func logIn(server: String, username: String, password: String) async {
    guard connectionState != .connecting, !isSigningOut else { return }
    stopRetryingConnection()
    let attemptID = UUID()
    connectionAttemptID = attemptID
    usesSavedLogin = false
    var loginToStore: StoredLogin?
    do {
      let configuration = try NavidromeConfiguration(
        server: server,
        username: username,
        password: password
      )
      let login = StoredLogin(configuration: configuration)
      loginToStore = login
      try await establishConnection(
        configuration: configuration,
        loginToStore: login,
        attemptID: attemptID
      )
    } catch is CancellationError {
      return
    } catch {
      guard attemptID == connectionAttemptID else { return }
      handleConnectionFailure(error, configuration: configuration, loginToStore: loginToStore)
    }
  }

  func savedLogin() async -> StoredLogin? {
    // Signing out deletes it.
    isSigningOut ? nil : try? await loadStoredLogin()
  }

  func signOut() async {
    guard !isSigningOut else { return }
    isSigningOut = true
    automaticConnectionTask?.cancel()
    automaticConnectionTask = nil
    resetConnectionState(to: .disconnected)
    defer { isSigningOut = false }
    do {
      try await inLoginStore(deleteLogin)
    } catch {
      connectionState = .failed(error.localizedDescription)
    }
  }

  private func loadStoredLogin() async throws -> StoredLogin? {
    try await inLoginStore(loadLogin)
  }

  /// Away from the main thread, and in the order asked for: a save that is on its way when the user signs out must not
  /// come after the delete.
  private func inLoginStore<Output: Sendable>(_ work: @escaping @Sendable () throws -> Output) async throws -> Output {
    try await withCheckedThrowingContinuation { continuation in
      loginStore.async { continuation.resume(with: Result(catching: work)) }
    }
  }

  private func establishConnection(
    configuration: NavidromeConfiguration,
    preservingExistingClient: Bool = false,
    loginToStore: StoredLogin? = nil,
    attemptID requestedAttemptID: UUID? = nil
  ) async throws {
    let attemptID = requestedAttemptID ?? UUID()
    if requestedAttemptID != nil {
      guard attemptID == connectionAttemptID else { throw CancellationError() }
    }
    prepareForConnection(
      configuration: configuration,
      preservingExistingClient: preservingExistingClient,
      attemptID: attemptID
    )
    let client = NavidromeClient(configuration: configuration, session: urlSession)
    let serverDetails = try await client.ping()
    try await finishConnection(
      client: client, serverDetails: serverDetails, loginToStore: loginToStore, attemptID: attemptID)
  }

  /// The server accepted the login: saves it if it is new, and starts the session.
  private func finishConnection(
    client: NavidromeClient,
    serverDetails: ServerDetails,
    loginToStore: StoredLogin?,
    attemptID: UUID
  ) async throws {
    try Task.checkCancellation()
    guard attemptID == connectionAttemptID else { throw CancellationError() }
    if let loginToStore {
      // Do not publish a connected session while Sign Out could race an older save. A retry ends its quiet part
      // here: while connecting, no other login can be entered or saved.
      connectionState = .connecting
      try await inLoginStore { [saveLogin] in try saveLogin(loginToStore) }
      try Task.checkCancellation()
      guard attemptID == connectionAttemptID else { throw CancellationError() }
    }
    self.client = client
    self.serverDetails = serverDetails
    activeSessionID = UUID()
    connectionAttemptID = nil
    stopRetryingConnection()
    artworkURLs.removeAll()
    let serverURL = client.configuration.serverURL
    connectionState = .connected(serverURL.host ?? serverURL.absoluteString)
  }

  private func prepareForConnection(
    configuration: NavidromeConfiguration,
    preservingExistingClient: Bool = false,
    attemptID: UUID
  ) {
    ArtworkImageCache.shared.resetMemory()
    activeSessionID = nil
    connectionAttemptID = attemptID
    forgetPages()
    handledPlayQueueIdentity = nil
    albumRatingOverrides.removeAll()
    albumFavouriteOverrides.removeAll()
    favouriteUpdates.removeAll()
    isUpdatingAlbumRating = false
    actionFailure = nil
    ratingUpdateSessionID = nil
    if !preservingExistingClient {
      client = nil
    }
    self.configuration = configuration
    serverDetails = nil
    connectionState = .connecting
  }

  private func handleConnectionFailure(
    _ error: Error,
    configuration: NavidromeConfiguration? = nil,
    loginToStore: StoredLogin? = nil
  ) {
    client = nil
    activeSessionID = nil
    connectionAttemptID = nil
    serverDetails = nil
    forgetPages()
    self.configuration = configuration
    isUpdatingAlbumRating = false
    actionFailure = nil
    ratingUpdateSessionID = nil
    connectionState = .failed(error.localizedDescription)
    stopRetryingConnection()
    if let configuration, Self.serverIsUnreachable(error) {
      scheduleConnectionRetry(configuration: configuration, loginToStore: loginToStore)
    }
  }

  /// No answer from the server itself, so a later try can work. A refusal, such as a wrong password, stays one.
  private static func serverIsUnreachable(_ error: Error) -> Bool {
    if case .httpStatus(let status)? = error as? NavidromeError {
      // A proxy answers for a server that is down.
      return (502...504).contains(status)
    }
    switch (error as? URLError)?.code {
    case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost,
      .notConnectedToInternet:
      return true
    default:
      return false
    }
  }

  /// Asks the server quietly, with growing waits, and connects once it answers (REQ-SRV-5).
  private func scheduleConnectionRetry(
    configuration: NavidromeConfiguration,
    loginToStore: StoredLogin?
  ) {
    let client = NavidromeClient(configuration: configuration, session: urlSession)
    let attemptID = UUID()
    connectionAttemptID = attemptID
    isRetryingConnection = true
    retriedLogin = loginToStore
    retryTask = Task { @MainActor [weak self, firstRetryDelay, longestRetryDelay] in
      var delay = firstRetryDelay
      while true {
        try? await Task.sleep(for: delay)
        delay = min(delay * 2, longestRetryDelay)
        guard !Task.isCancelled, self != nil else { return }
        do {
          let serverDetails = try await client.ping()
          try await self?.finishConnection(
            client: client, serverDetails: serverDetails, loginToStore: loginToStore,
            attemptID: attemptID)
          return
        } catch {
          guard !Task.isCancelled, let self, attemptID == self.connectionAttemptID else { return }
          if Self.serverIsUnreachable(error) { continue }
          self.handleConnectionFailure(error, configuration: configuration)
          return
        }
      }
    }
  }

  func stopRetryingConnection() {
    retryTask?.cancel()
    retryTask = nil
    retriedLogin = nil
    isRetryingConnection = false
  }

  private func resetConnectionState(to state: ConnectionState) {
    stopRetryingConnection()
    usesSavedLogin = false
    ArtworkImageCache.shared.forgetEverything()
    client = nil
    configuration = nil
    activeSessionID = nil
    connectionAttemptID = nil
    serverDetails = nil
    handledPlayQueueIdentity = nil
    albumRatingOverrides.removeAll()
    albumFavouriteOverrides.removeAll()
    favouriteUpdates.removeAll()
    isUpdatingAlbumRating = false
    actionFailure = nil
    ratingUpdateSessionID = nil
    artworkURLs.removeAll()
    forgetPages()
    connectionState = state
  }

  func isCurrentSession(_ sessionID: UUID) -> Bool {
    sessionID == activeSessionID
  }

  func sessionRequestContext() -> SessionRequestContext? {
    guard let client, let activeSessionID else { return nil }
    return SessionRequestContext(client: client, sessionID: activeSessionID)
  }

  func isCurrent(_ request: SessionRequestContext) -> Bool {
    isCurrentSession(request.sessionID)
  }

  func rating(for album: RemoteAlbum) -> Int? {
    rating(forAlbumID: album.id, fallback: album.userRating)
  }

  func rating(forAlbumID albumID: String, fallback: Int? = nil) -> Int? {
    let rating = albumRatingOverrides[albumID] ?? fallback
    return rating == 0 ? nil : rating
  }

  func rememberRating(_ rating: Int?, forAlbumID albumID: String) {
    albumRatingOverrides[albumID] = rating ?? 0
  }

  func updateAlbumRating(_ rating: Int, forAlbumID albumID: String, fallback: Int?) async {
    guard let request = sessionRequestContext(), beginAlbumRatingUpdate() else { return }
    defer { finishAlbumRatingUpdate(for: request) }

    let previousRating = self.rating(forAlbumID: albumID, fallback: fallback)
    actionFailure = nil
    rememberRating(rating, forAlbumID: albumID)

    do {
      try await request.client.setRating(id: albumID, rating: rating)
      guard isCurrent(request) else { return }
    } catch {
      guard isCurrent(request) else { return }
      rememberRating(previousRating, forAlbumID: albumID)
      actionFailure = ActionFailure(title: "Couldn't Save Rating", message: error.localizedDescription) { [weak self] in
        Task { await self?.updateAlbumRating(rating, forAlbumID: albumID, fallback: fallback) }
      }
    }
  }

  /// A rating or favourite is on its way to the server.
  var isUpdatingAlbums: Bool { isUpdatingAlbumRating || !favouriteUpdates.isEmpty }

  func isFavourite(_ album: RemoteAlbum) -> Bool {
    albumFavouriteOverrides[album.id] ?? (album.starred?.nonEmpty != nil)
  }

  func setFavourite(_ isFavourite: Bool, album: RemoteAlbum) async {
    // One at a time per album: the server may answer two in either order.
    guard let request = sessionRequestContext(), favouriteUpdates.insert(album.id).inserted else { return }
    albumChanges += 1
    defer {
      // A new session starts without them, and may have one of its own for the album.
      if isCurrent(request) {
        favouriteUpdates.remove(album.id)
        albumChanges += 1
      }
    }
    let previous = self.isFavourite(album)
    albumFavouriteOverrides[album.id] = isFavourite
    do {
      try await request.client.setFavourite(albumID: album.id, isFavourite: isFavourite)
    } catch {
      guard isCurrent(request) else { return }
      albumFavouriteOverrides[album.id] = previous
      actionFailure = ActionFailure(title: "Couldn't Save Favourite", message: error.localizedDescription) { [weak self] in
        Task { await self?.setFavourite(isFavourite, album: album) }
      }
    }
  }

  func playlistSaved() {
    playlistPages.forgetAll()
    savedPlaylistCount += 1
  }

  func dismissActionFailure() {
    actionFailure = nil
  }

  func beginAlbumRatingUpdate() -> Bool {
    guard !isUpdatingAlbumRating else { return false }
    isUpdatingAlbumRating = true
    albumChanges += 1
    ratingUpdateSessionID = activeSessionID
    return true
  }

  func finishAlbumRatingUpdate() {
    isUpdatingAlbumRating = false
    albumChanges += 1
    ratingUpdateSessionID = nil
  }

  func finishAlbumRatingUpdate(for request: SessionRequestContext) {
    guard ratingUpdateSessionID == request.sessionID else { return }
    finishAlbumRatingUpdate()
  }

  func hasHandledPlayQueue(_ queue: RemotePlayQueue) -> Bool {
    handledPlayQueueIdentity == queue.handoffIdentity
  }

  func markPlayQueueHandled(_ queue: RemotePlayQueue) {
    handledPlayQueueIdentity = queue.handoffIdentity
  }

  /// An album with its songs, read once per session however many views ask: queue headers, Now Playing, playlists and
  /// the albums around an opened one.
  func albumPage(id albumID: String) async -> AlbumPage? {
    guard let request = sessionRequestContext() else { return albumPages[albumID] }
    let page = await albumPages.page(albumID) { try await request.client.album(id: albumID) }
    return isCurrent(request) ? page : nil
  }

  func albumMetadata(id albumID: String) async -> RemoteAlbum? { await albumPage(id: albumID)?.album }

  func artistPage(id artistID: String) async -> ArtistPage? {
    guard let request = sessionRequestContext() else { return artistPages[artistID] }
    let page = await artistPages.page(artistID) { try await request.client.artist(id: artistID) }
    return isCurrent(request) ? page : nil
  }

  func cachedAlbumPage(id albumID: String) -> AlbumPage? { albumPages[albumID] }
  func cachedArtistPage(id artistID: String) -> ArtistPage? { artistPages[artistID] }
  func cachedAlbumMetadata(id albumID: String) -> RemoteAlbum? { albumPages[albumID]?.album }
  func openedAlbum(id albumID: String) -> RemoteAlbum? { cachedAlbumMetadata(id: albumID) ?? openedAlbums[albumID] }
  func openedArtist(id artistID: String) -> RemoteArtist? { artistPages[artistID]?.artist ?? openedArtists[artistID] }
  /// Without its songs: Home's, which lists them all.
  func openedPlaylist(id playlistID: String) -> RemotePlaylist? {
    homeLists.playlists?.first { $0.id == playlistID }
  }

  func cachedPlaylist(id playlistID: String) -> RemotePlaylist? { playlistPages[playlistID] }
  func cachedAppearances(artistID: String) -> [RemoteAlbum] { appearances[artistID] ?? [] }

  func readAlbumPage(id: String) async throws -> AlbumPage? {
    let changes = albumChanges
    guard let page = try await read(id, into: albumPages, { try await $0.album(id: id) }) else { return nil }
    takeMarks(of: [page.album], since: changes)
    return page
  }

  func readArtistPage(id: String) async throws -> ArtistPage? {
    let changes = albumChanges
    guard let page = try await read(id, into: artistPages, { try await $0.artist(id: id) }) else { return nil }
    takeMarks(of: page.albums, since: changes)
    return page
  }

  func readPlaylist(id: String) async throws -> RemotePlaylist? {
    try await read(id, into: playlistPages) { try await $0.playlist(id: id) }
  }

  /// Another app may have changed a rating or favourite since it was changed here.
  func takeMarks(of albums: [RemoteAlbum], since changes: Int) {
    guard changes == albumChanges, !isUpdatingAlbums else { return }
    for album in albums {
      let rating = album.userRating ?? 0, isFavourite = album.starred?.nonEmpty != nil
      if (self.rating(for: album) ?? 0) != rating { rememberRating(rating, forAlbumID: album.id) }
      if self.isFavourite(album) != isFavourite { albumFavouriteOverrides[album.id] = isFavourite }
    }
  }

  /// The server's page, read even when one is remembered; nil once nobody waits for it.
  private func read<Page>(
    _ id: String, into pages: SessionPages<Page>, _ read: (NavidromeClient) async throws -> Page
  ) async throws -> Page? {
    guard let request = sessionRequestContext() else { return nil }
    let number = pages.nextRead()
    do {
      let page = try await read(request.client)
      guard !Task.isCancelled, isCurrent(request) else { return nil }
      // A read that began later may have answered already.
      return pages.remember(page, id: id, read: number) ? page : pages[id] ?? page
    } catch {
      guard !Task.isCancelled, isCurrent(request) else { return nil }
      throw error
    }
  }

  /// Albums of others with a song by the artist. None when they can't be read: the page works without them.
  func appearances(of page: ArtistPage) async -> [RemoteAlbum] {
    guard let request = sessionRequestContext(), !page.artist.isVariousArtists else { return [] }
    let known = Set(page.albums.map(\.id))
    let albums = await appearances.page(page.artist.id) {
      try await request.client.albums(featuring: page.artist, besides: known)
    }
    return isCurrent(request) ? albums ?? [] : []
  }

  func noteOpenedAlbum(_ album: RemoteAlbum) { openedAlbums[album.id] = album }
  func noteOpenedArtist(_ artist: RemoteArtist) { openedArtists[artist.id] = artist }
  func forgetAlbumPage(id albumID: String) { albumPages.forget(albumID) }
  func forgetArtistPage(id artistID: String) {
    artistPages.forget(artistID)
    appearances.forget(artistID)
  }

  private func forgetPages() {
    albumPages.forgetAll()
    artistPages.forgetAll()
    playlistPages.forgetAll()
    appearances.forgetAll()
    openedAlbums.removeAll()
    openedArtists.removeAll()
    homeLists = HomeLists()
    artistLists = ArtistLists()
    albumList = nil
    lastScan = nil
  }

  /// Asks whether the server has scanned its music since the last time.
  func checkForLibraryChanges() async {
    guard let request = sessionRequestContext(), let scan = try? await request.client.lastScan(), isCurrent(request)
    else { return }
    if let lastScan, lastScan != scan { libraryChanges += 1 }
    lastScan = scan
  }

  func refreshArtwork(id: String?) async {
    let urls = ArtworkPurpose.allCases.compactMap { artworkURL(id: id, purpose: $0) }
    await ArtworkImageCache.shared.invalidate(urls: urls)
  }

  func artworkURL(id: String?, purpose: ArtworkPurpose = .standard) -> URL? {
    guard let id, !id.isEmpty, let configuration else { return nil }
    let size = purpose.rawValue
    let key = "\(id):\(size)"
    if let cached = artworkURLs[key] { return cached }
    let salt = String(NavidromeConfiguration.md5("artwork:\(key)").prefix(12))
    let url = try? configuration.coverArtURL(id: id, size: size, salt: salt)
    artworkURLs[key] = url
    return url
  }

  func cover(id: String?) -> CoverReference? {
    guard let id, let thumbnailURL = artworkURL(id: id, purpose: .small),
      let nowPlayingURL = artworkURL(id: id, purpose: .nowPlaying)
    else { return nil }
    return CoverReference(id: id, thumbnailURL: thumbnailURL, nowPlayingURL: nowPlayingURL)
  }

  func queueEntries(for songs: [RemoteSong], albumContinuationID: String? = nil) throws -> [QueueEntry] {
    guard let configuration else { throw CredentialStoreError.notConnected }
    return try songs.map { song in
      var entry = QueueEntry.remoteSong(
        song, streamURL: try configuration.originalStreamURL(songID: song.id), cover: cover(id: song.albumArtworkID))
      entry.albumContinuationID = albumContinuationID
      return entry
    }
  }

  /// `startsPlaying`: false for a queue that is put back as it was left.
  func play(
    songs: [RemoteSong],
    startAt index: Int = 0,
    positionMilliseconds: Int = 0,
    startsPlaying: Bool = true,
    albumContinuationID: String? = nil,
    playlistName: String? = nil,
    with player: PlayerController
  ) {
    do {
      player.replaceQueue(
        try queueEntries(for: songs, albumContinuationID: albumContinuationID),
        startAt: index,
        positionSeconds: Double(positionMilliseconds) / 1_000,
        startsPlaying: startsPlaying,
        playlistName: playlistName)
    } catch {
      player.report(error: error)
    }
  }

  func append(songs: [RemoteSong], albumContinuationID: String? = nil, to player: PlayerController) {
    do {
      player.enqueue(try queueEntries(for: songs, albumContinuationID: albumContinuationID))
    } catch {
      player.report(error: error)
    }
  }

  /// After the current song; with none, or with none after it, at the end.
  func playNext(songs: [RemoteSong], in player: PlayerController) {
    guard let next = player.nextEntry else { return append(songs: songs, to: player) }
    do {
      player.insert(try queueEntries(for: songs), before: next.id)
    } catch {
      player.report(error: error)
    }
  }

  func append(libraryItems: [LibraryQueueDragItem], to player: PlayerController) async {
    await insert(libraryItems: libraryItems, before: nil, into: player)
  }

  func insert(
    libraryItems: [LibraryQueueDragItem],
    before entryID: UUID?,
    into player: PlayerController
  ) async {
    guard let client, let sessionID = activeSessionID, !libraryItems.isEmpty else { return }
    do {
      var songs: [RemoteSong] = []
      for item in libraryItems {
        songs += try await self.songs(of: item, client: client)
        guard isCurrentSession(sessionID) else { return }
      }
      player.insert(try queueEntries(for: songs), before: entryID)
    } catch {
      guard isCurrentSession(sessionID) else { return }
      player.report(error: error)
    }
  }

  private func songs(of item: LibraryQueueDragItem, client: NavidromeClient) async throws -> [RemoteSong] {
    switch item.kind {
    case .album:
      return try await client.album(id: item.id).songs
    case .albumDisc:
      guard let discNumber = item.discNumber else { return [] }
      return try await client.album(id: item.id).songs.filter { max(1, $0.discNumber ?? 1) == discNumber }
    case .artist:
      let artist = try await client.artist(id: item.id)
      return try await songs(
        of: Discography(artist, newestFirst: Discography.savedOrderIsNewestFirst).own, client: client)
    case .playlist:
      return try await client.playlist(id: item.id).songs
    case .song:
      return try await fetchSongs(ids: [item.id], client: client)
    case .songs:
      return try await fetchSongs(ids: item.songIDs ?? [], client: client)
    }
  }

  func songs(of albums: [RemoteAlbum]) async throws -> [RemoteSong] {
    guard let client, let sessionID = activeSessionID else {
      throw CredentialStoreError.notConnected
    }
    let songs = try await songs(of: albums, client: client)
    guard isCurrentSession(sessionID) else { throw CancellationError() }
    return songs
  }

  private func songs(of albums: [RemoteAlbum], client: NavidromeClient) async throws -> [RemoteSong] {
    try await inOrder(albums) { try await client.album(id: $0.id).songs }.flatMap(\.self)
  }

  private func fetchSongs(ids: [String], client: NavidromeClient) async throws -> [RemoteSong] {
    // Dragged from a page, they are in memory.
    let wanted = Set(ids)
    let known = Dictionary(
      (Array(albumPages.all.lazy.map(\.songs)) + playlistPages.all.lazy.map(\.songs)).lazy.joined()
        .filter { wanted.contains($0.id) }.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    let songs = try await inOrder(ids) { id in
      if let song = known[id] { song } else { try await client.song(id: id) }
    }
    return songs.map { song in
      song.albumId.flatMap(openedAlbum(id:)).map(song.applyingAlbum) ?? song
    }
  }
}

/// Reads all at once and answers in the order asked.
private func inOrder<Input: Sendable, Output: Sendable>(
  _ inputs: [Input], _ read: @escaping @Sendable (Input) async throws -> Output
) async throws -> [Output] {
  try await withThrowingTaskGroup(of: (Int, Output).self) { group in
    for (index, input) in inputs.enumerated() {
      group.addTask { (index, try await read(input)) }
    }
    var outputs: [(Int, Output)] = []
    for try await output in group { outputs.append(output) }
    return outputs.sorted { $0.0 < $1.0 }.map(\.1)
  }
}
