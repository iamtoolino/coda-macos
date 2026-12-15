import Combine
import Foundation

enum SidebarDestination: String, CaseIterable, Identifiable, Sendable {
  case home
  case search
  case artists
  case albums

  var id: Self { self }

  var title: String {
    switch self {
    case .home: "Home"
    case .search: "Search"
    case .artists: "Artists"
    case .albums: "Albums"
    }
  }

  var systemImage: String {
    switch self {
    case .home: "house"
    case .search: "magnifyingglass"
    case .artists: "person.2"
    case .albums: "square.stack"
    }
  }
}

enum LibraryRoute: Hashable, Sendable {
  case artistsCollection(ArtistCollectionKind)
  case albumCollection(AlbumCollectionKind)
  case artist(String)
  case album(String)
  case playlist(String)

  var displayedAlbumID: String? {
    switch self {
    case .album(let id): id
    default: nil
    }
  }
}

enum ConnectionState: Equatable, Sendable {
  case disconnected
  case connecting
  case connected(String)
  case failed(String)
}

enum ArtworkPurpose: Int, Sendable {
  case standard = 472
  case nowPlaying = 1_440
}

struct PreparedQueueSongs: Sendable {
  let songs: [RemoteSong]
  let canonicalArtworkIDsBySongID: [String: String]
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
  @Published var selectedRoot: SidebarDestination = .home
  @Published var path: [LibraryRoute] = []
  @Published private(set) var rootToken = UUID()
  @Published private var albumRatingOverrides: [String: Int] = [:]
  @Published private(set) var isUpdatingAlbumRating = false
  @Published private(set) var albumRatingErrorMessage: String?
  @Published private(set) var isSigningOut = false
  /// Counts playlists saved from the queue, so Home reads its Playlists again after each (REQ-QUEUE-1).
  @Published private(set) var savedPlaylistCount = 0

  private var artworkURLs: [String: URL] = [:]
  private var albumMetadataCache: [String: RemoteAlbum] = [:]
  private var albumMetadataRequests: [String: (token: UUID, task: Task<RemoteAlbum?, Never>)] =
    [:]
  private var automaticConnectionTask: Task<Void, Never>?
  /// Whether Coda keeps asking an unreachable server until it answers (REQ-SRV-5).
  @Published private(set) var isRetryingConnection = false
  private var retryTask: Task<Void, Never>?
  /// The login being retried when it is not saved yet.
  private var retriedLogin: StoredLogin?
  private let firstRetryDelay: Duration
  private let longestRetryDelay: Duration
  private let urlSession: URLSession
  private let saveLogin: @Sendable (StoredLogin) throws -> Void
  private var connectionAttemptID: UUID?
  private var ratingUpdateSessionID: UUID?

  var hasEstablishedConnection: Bool {
    client != nil && activeSessionID != nil
  }

  var isRestoringConnection: Bool {
    connectionState == .connecting
      && configuration != nil
      && client != nil
      && activeSessionID == nil
  }

  init(
    loadCredentials: Bool = true,
    urlSession: URLSession = CodaURLSessions.api,
    firstRetryDelay: Duration = .seconds(2),
    longestRetryDelay: Duration = .seconds(60),
    saveLogin: @escaping @Sendable (StoredLogin) throws -> Void = { try CredentialStore.save($0) }
  ) {
    self.urlSession = urlSession
    self.firstRetryDelay = firstRetryDelay
    self.longestRetryDelay = longestRetryDelay
    self.saveLogin = saveLogin
    guard loadCredentials else { return }
    do {
      guard let login = try CredentialStore.load() else { return }
      let configuration = try login.configuration
      self.configuration = configuration
      client = NavidromeClient(configuration: configuration, session: urlSession)
      connectionState = .connecting
    } catch {
      connectionState = .failed(error.localizedDescription)
    }
  }

  /// Connects with the saved login at launch. A window opened again later leaves the connection as it is.
  func startAutomaticConnection() {
    guard isRestoringConnection, automaticConnectionTask == nil, !isSigningOut, let configuration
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
    connectionState = .connecting
    do {
      var login = loginToStore
      if login == nil { login = try await Self.loadStoredLogin() }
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
    try? await Self.loadStoredLogin()
  }

  func signOut() async {
    guard !isSigningOut else { return }
    isSigningOut = true
    automaticConnectionTask?.cancel()
    automaticConnectionTask = nil
    resetConnectionState(to: .disconnected)
    defer { isSigningOut = false }
    do {
      try await Task.detached(priority: .userInitiated) {
        try CredentialStore.delete()
      }.value
    } catch {
      connectionState = .failed(error.localizedDescription)
    }
  }

  private static func loadStoredLogin() async throws -> StoredLogin? {
    try await Task.detached(priority: .userInitiated) {
      try CredentialStore.load()
    }.value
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
      let saveLogin = saveLogin
      try await Task.detached(priority: .userInitiated) {
        try saveLogin(loginToStore)
      }.value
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
    path.removeAll()
    rootToken = UUID()
  }

  private func prepareForConnection(
    configuration: NavidromeConfiguration,
    preservingExistingClient: Bool = false,
    attemptID: UUID
  ) {
    ArtworkImageCache.shared.resetMemory()
    activeSessionID = nil
    connectionAttemptID = attemptID
    clearAlbumMetadata()
    handledPlayQueueIdentity = nil
    albumRatingOverrides.removeAll()
    isUpdatingAlbumRating = false
    albumRatingErrorMessage = nil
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
    clearAlbumMetadata()
    self.configuration = configuration
    isUpdatingAlbumRating = false
    albumRatingErrorMessage = nil
    ratingUpdateSessionID = nil
    connectionState = .failed(error.localizedDescription)
    path.removeAll()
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
    ArtworkImageCache.shared.resetMemory()
    client = nil
    configuration = nil
    activeSessionID = nil
    connectionAttemptID = nil
    serverDetails = nil
    handledPlayQueueIdentity = nil
    albumRatingOverrides.removeAll()
    isUpdatingAlbumRating = false
    albumRatingErrorMessage = nil
    ratingUpdateSessionID = nil
    artworkURLs.removeAll()
    clearAlbumMetadata()
    connectionState = state
    selectedRoot = .home
    path.removeAll()
    rootToken = UUID()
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

  func selectRoot(_ destination: SidebarDestination) {
    if selectedRoot == destination {
      if destination == .search {
        path.removeAll()
        rootToken = UUID()
        return
      }
      guard !path.isEmpty else { return }
      path.removeAll()
      return
    }
    selectedRoot = destination
    path.removeAll()
    rootToken = UUID()
  }

  func open(_ route: LibraryRoute) {
    if let displayedAlbumID = route.displayedAlbumID,
      path.last?.displayedAlbumID == displayedAlbumID
    {
      return
    }
    guard path.last != route else { return }
    path.append(route)
  }

  @discardableResult
  func goBack() -> Bool {
    guard !path.isEmpty else { return false }
    path.removeLast()
    return true
  }

  func rating(for album: RemoteAlbum) -> Int? {
    rating(forAlbumID: album.id, fallback: album.userRating)
  }

  func rating(forAlbumID albumID: String, fallback: Int? = nil) -> Int? {
    guard let override = albumRatingOverrides[albumID] else { return fallback }
    return override == 0 ? nil : override
  }

  func rememberRating(_ rating: Int?, forAlbumID albumID: String) {
    albumRatingOverrides[albumID] = rating ?? 0
  }

  func updateAlbumRating(_ rating: Int, forAlbumID albumID: String, fallback: Int?) async {
    guard let request = sessionRequestContext(), beginAlbumRatingUpdate() else { return }
    defer { finishAlbumRatingUpdate(for: request) }

    let previousRating = self.rating(forAlbumID: albumID, fallback: fallback)
    albumRatingErrorMessage = nil
    rememberRating(rating, forAlbumID: albumID)

    do {
      try await request.client.setRating(id: albumID, rating: rating)
      guard isCurrent(request) else { return }
    } catch {
      guard isCurrent(request) else { return }
      rememberRating(previousRating, forAlbumID: albumID)
      albumRatingErrorMessage = error.localizedDescription
    }
  }

  func playlistSaved() {
    savedPlaylistCount += 1
  }

  func dismissAlbumRatingError() {
    albumRatingErrorMessage = nil
  }

  func beginAlbumRatingUpdate() -> Bool {
    guard !isUpdatingAlbumRating else { return false }
    isUpdatingAlbumRating = true
    ratingUpdateSessionID = activeSessionID
    return true
  }

  func finishAlbumRatingUpdate() {
    isUpdatingAlbumRating = false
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

  /// Album summaries for optional context such as queue headers, Now Playing and playlist groups.
  /// Results are shared for the current session and concurrent requests share one fetch.
  func albumMetadata(id albumID: String) async -> RemoteAlbum? {
    if let album = albumMetadataCache[albumID] { return album }
    if let pending = albumMetadataRequests[albumID] { return await pending.task.value }
    guard let request = sessionRequestContext() else { return nil }
    let token = UUID()
    let task = Task { try? await request.client.album(id: albumID).album }
    albumMetadataRequests[albumID] = (token, task)
    let album = await task.value
    // A refresh or session change while loading discards the request without caching it.
    if albumMetadataRequests[albumID]?.token == token {
      albumMetadataRequests[albumID] = nil
      if let album { albumMetadataCache[albumID] = album }
    }
    return isCurrent(request) ? album : nil
  }

  func cachedAlbumMetadata(id albumID: String) -> RemoteAlbum? {
    albumMetadataCache[albumID]
  }

  func rememberAlbumMetadata(_ album: RemoteAlbum) {
    albumMetadataCache[album.id] = album
  }

  func invalidateAlbumMetadata(id albumID: String) {
    albumMetadataCache[albumID] = nil
    albumMetadataRequests[albumID] = nil
  }

  private func clearAlbumMetadata() {
    albumMetadataCache.removeAll()
    albumMetadataRequests.removeAll()
  }

  func refreshArtwork(
    id: String?,
    purposes: [ArtworkPurpose] = [.standard]
  ) async {
    let urls = purposes.compactMap { artworkURL(id: id, purpose: $0) }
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

  static func resolvedAlbumArtworkID(
    for song: RemoteSong,
    canonicalAlbumArtworkID: String?,
    canonicalAlbumArtworkIDsBySongID: [String: String] = [:]
  ) -> String? {
    if let artworkID = canonicalAlbumArtworkIDsBySongID[song.id], !artworkID.isEmpty {
      return artworkID
    }
    if let canonicalAlbumArtworkID, !canonicalAlbumArtworkID.isEmpty {
      return canonicalAlbumArtworkID
    }
    return song.albumArtworkID
  }

  func queueEntries(
    for songs: [RemoteSong],
    canonicalAlbumArtworkID: String? = nil,
    canonicalAlbumArtworkIDsBySongID: [String: String] = [:],
    albumContinuationID: String? = nil
  ) throws -> [QueueEntry] {
    guard let configuration else { throw CredentialStoreError.notConnected }
    return try songs.map { song in
      let streamURL = try configuration.originalStreamURL(songID: song.id)
      let artworkID = Self.resolvedAlbumArtworkID(
        for: song,
        canonicalAlbumArtworkID: canonicalAlbumArtworkID,
        canonicalAlbumArtworkIDsBySongID: canonicalAlbumArtworkIDsBySongID
      )
      var entry = QueueEntry.remoteSong(
        song,
        streamURL: streamURL,
        artworkURL: artworkURL(id: artworkID),
        nowPlayingArtworkURL: artworkURL(id: artworkID, purpose: .nowPlaying)
      )
      entry.albumContinuationID = albumContinuationID
      return entry
    }
  }

  func play(
    songs: [RemoteSong],
    startAt index: Int = 0,
    positionMilliseconds: Int = 0,
    scrollQueueToCurrent: Bool = false,
    canonicalAlbumArtworkID: String? = nil,
    canonicalAlbumArtworkIDsBySongID: [String: String] = [:],
    albumContinuationID: String? = nil,
    with player: PlayerController
  ) {
    do {
      let entries = try queueEntries(
        for: songs,
        canonicalAlbumArtworkID: canonicalAlbumArtworkID,
        canonicalAlbumArtworkIDsBySongID: canonicalAlbumArtworkIDsBySongID,
        albumContinuationID: albumContinuationID
      )
      player.replaceQueue(
        entries,
        startAt: index,
        positionSeconds: Double(positionMilliseconds) / 1_000,
        scrollQueueToTop: !scrollQueueToCurrent,
        scrollQueueToCurrent: scrollQueueToCurrent
      )
    } catch {
      player.report(error: error)
    }
  }

  func restore(
    songs: [RemoteSong],
    startAt index: Int,
    positionMilliseconds: Int,
    with player: PlayerController
  ) {
    do {
      let entries = try queueEntries(for: songs)
      player.replaceQueue(
        entries,
        startAt: index,
        positionSeconds: Double(positionMilliseconds) / 1_000,
        startsPlaying: false,
        scrollQueueToCurrent: true
      )
    } catch {
      player.report(error: error)
    }
  }

  func append(
    songs: [RemoteSong],
    canonicalAlbumArtworkID: String? = nil,
    canonicalAlbumArtworkIDsBySongID: [String: String] = [:],
    albumContinuationID: String? = nil,
    to player: PlayerController
  ) {
    do {
      player.enqueue(
        try queueEntries(
          for: songs,
          canonicalAlbumArtworkID: canonicalAlbumArtworkID,
          canonicalAlbumArtworkIDsBySongID: canonicalAlbumArtworkIDsBySongID,
          albumContinuationID: albumContinuationID
        )
      )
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
      var canonicalArtworkIDsBySongID: [String: String] = [:]
      var continuationIDs: [String?] = []
      for item in libraryItems {
        let previousCount = songs.count
        switch item.kind {
        case .album:
          let page = try await client.album(id: item.id)
          let albumSongs = page.songs
          songs.append(contentsOf: albumSongs)
          rememberCanonicalArtwork(
            page.album.artworkID,
            for: albumSongs,
            in: &canonicalArtworkIDsBySongID
          )
        case .albumDisc:
          guard let discNumber = item.discNumber else { continue }
          let page = try await client.album(id: item.id)
          let discSongs = page.songs.filter { max(1, $0.discNumber ?? 1) == discNumber }
          songs.append(contentsOf: discSongs)
          rememberCanonicalArtwork(
            page.album.artworkID,
            for: discSongs,
            in: &canonicalArtworkIDsBySongID
          )
        case .artist:
          let artist = try await client.artist(id: item.id)
          let prepared = try await prepareQueueSongs(for: artist.albums, client: client)
          songs.append(contentsOf: prepared.songs)
          canonicalArtworkIDsBySongID.merge(
            prepared.canonicalArtworkIDsBySongID,
            uniquingKeysWith: { _, later in later }
          )
        case .playlist:
          songs.append(contentsOf: try await client.playlist(id: item.id).songs)
        case .song:
          let song = try await client.song(id: item.id)
          songs.append(song)
          rememberCanonicalArtwork(
            item.canonicalAlbumArtworkID,
            for: [song],
            in: &canonicalArtworkIDsBySongID
          )
        case .songs:
          let fetchedSongs = try await fetchSongs(ids: item.songIDs ?? [], client: client)
          songs.append(contentsOf: fetchedSongs)
          rememberCanonicalArtwork(
            item.canonicalAlbumArtworkID,
            for: fetchedSongs,
            in: &canonicalArtworkIDsBySongID
          )
        }
        continuationIDs.append(contentsOf: repeatElement(
          item.kind == .songs ? item.albumContinuationID : nil,
          count: songs.count - previousCount
        ))
        guard isCurrentSession(sessionID) else { return }
      }
      guard isCurrentSession(sessionID) else { return }
      var entries = try queueEntries(
        for: songs,
        canonicalAlbumArtworkIDsBySongID: canonicalArtworkIDsBySongID
      )
      for index in entries.indices {
        entries[index].albumContinuationID = continuationIDs[index]
      }
      player.insert(entries, before: entryID)
    } catch {
      guard isCurrentSession(sessionID) else { return }
      player.report(error: error)
    }
  }

  func prepareQueueSongs(for albums: [RemoteAlbum]) async throws -> PreparedQueueSongs {
    guard let client, let sessionID = activeSessionID else {
      throw CredentialStoreError.notConnected
    }
    let prepared = try await prepareQueueSongs(for: albums, client: client)
    guard isCurrentSession(sessionID) else { throw CancellationError() }
    return prepared
  }

  private func prepareQueueSongs(
    for albums: [RemoteAlbum],
    client: NavidromeClient
  ) async throws -> PreparedQueueSongs {
    try await withThrowingTaskGroup(of: (Int, AlbumPage).self) { group in
      for (index, album) in albums.enumerated() {
        group.addTask {
          (index, try await client.album(id: album.id))
        }
      }

      var loadedAlbums: [(Int, AlbumPage)] = []
      for try await album in group {
        loadedAlbums.append(album)
      }
      var songs: [RemoteSong] = []
      var canonicalArtworkIDsBySongID: [String: String] = [:]
      for (_, page) in loadedAlbums.sorted(by: { $0.0 < $1.0 }) {
        songs.append(contentsOf: page.songs)
        rememberCanonicalArtwork(
          page.album.artworkID,
          for: page.songs,
          in: &canonicalArtworkIDsBySongID
        )
      }
      return PreparedQueueSongs(
        songs: songs,
        canonicalArtworkIDsBySongID: canonicalArtworkIDsBySongID
      )
    }
  }

  private func rememberCanonicalArtwork(
    _ artworkID: String?,
    for songs: [RemoteSong],
    in artworkIDsBySongID: inout [String: String]
  ) {
    guard let artworkID, !artworkID.isEmpty else { return }
    for song in songs {
      artworkIDsBySongID[song.id] = artworkID
    }
  }

  private func fetchSongs(ids: [String], client: NavidromeClient) async throws -> [RemoteSong] {
    try await withThrowingTaskGroup(of: (Int, RemoteSong).self) { group in
      for (index, id) in ids.enumerated() {
        group.addTask {
          (index, try await client.song(id: id))
        }
      }

      var songs: [(Int, RemoteSong)] = []
      for try await song in group {
        songs.append(song)
      }
      return songs.sorted { $0.0 < $1.0 }.map(\.1)
    }
  }
}
