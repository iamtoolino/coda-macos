import AppKit
import Combine
import Foundation

struct QueueHandoffSnapshot: Equatable, Sendable {
  let songIDs: [String]
  let currentIndex: Int
  let positionMilliseconds: Int64

  init(queue: [QueueEntry], currentIndex: Int?, positionSeconds: Double) {
    guard !queue.isEmpty, let currentIndex else {
      songIDs = []
      self.currentIndex = 0
      positionMilliseconds = 0
      return
    }

    songIDs = queue.map(\.sourceID)
    self.currentIndex = max(0, min(currentIndex, songIDs.count - 1))

    let milliseconds = max(0, positionSeconds.isFinite ? positionSeconds : 0) * 1_000
    positionMilliseconds =
      milliseconds >= Double(Int64.max) ? Int64.max : Int64(milliseconds.rounded())
  }
}

enum QueueHandoffDisposition: Equatable {
  case restore
  case offer
  case ignore
}

func queueHandoffDisposition(
  for queue: RemotePlayQueue?,
  allowsOwnedQueueRestore: Bool,
  localQueueIsEmpty: Bool,
  localPlaybackIsPlaying: Bool,
  queueWasHandled: Bool
) -> QueueHandoffDisposition {
  guard let queue, !queue.songs.isEmpty, !queueWasHandled, !localPlaybackIsPlaying else {
    return .ignore
  }
  if queue.wasWrittenByThisCoda {
    return allowsOwnedQueueRestore && localQueueIsEmpty ? .restore : .ignore
  }
  return .offer
}

@discardableResult
func waitForTerminationOperation(
  timeout: TimeInterval,
  operation: @escaping @Sendable () async -> Void
) -> Bool {
  let completion = DispatchSemaphore(value: 0)
  Task.detached {
    await operation()
    completion.signal()
  }
  return completion.wait(timeout: .now() + max(0, timeout)) == .success
}

struct QueueHandoffTerminationSave: Sendable {
  let client: NavidromeClient
  let snapshot: QueueHandoffSnapshot

  func perform() async {
    try? await client.savePlayQueue(
      songIDs: snapshot.songIDs,
      currentIndex: snapshot.currentIndex,
      positionMilliseconds: snapshot.positionMilliseconds
    )
  }
}

/// Keeps this Mac's queue, here and on the server, and offers another client's (ADR-0008).
@MainActor
final class QueueHandoffCoordinator: ObservableObject {
  private enum Ownership: Equatable {
    case none
    case awaitingInitialQueue(UUID)
    case local
  }

  private enum RefreshResult: Sendable {
    case success(RemotePlayQueue?)
    case failure
  }

  private struct SaveRequest: Sendable {
    let generation: UUID
    let sessionID: UUID
    let client: NavidromeClient
    let snapshot: QueueHandoffSnapshot
    let isPauseBoundary: Bool
  }

  private let session: AppSession
  private let player: PlayerController
  /// Nil where nothing is kept on disk, as in tests.
  private let ownQueues: OwnQueueStore?
  /// Keeps the answer Not Now; nil in tests that don't need it.
  private let defaults: UserDefaults?
  /// The connected login, and the last one while there is no connection.
  private var configuration: NavidromeConfiguration?
  private var account: String? { configuration.map(OwnQueue.account) }
  /// The queue put there when connecting, whose arrival in the player is not an edit.
  private var restoredEntryIDs: [UUID]?
  private var cancellables: Set<AnyCancellable> = []
  private var scheduledSaveTask: Task<Void, Never>?
  private var saveWorkerTask: Task<Void, Never>?
  private var refreshTask: Task<Void, Never>?
  private var lifecycleRefreshTask: Task<Void, Never>?
  private var pendingRequest: SaveRequest?
  private var saveGeneration = UUID()
  private var saveWorkerID: UUID?
  private var refreshID: UUID?
  private var ownership: Ownership = .none
  private var pauseSavePending = false

  /// A newer queue from another client, offered in the toolbar (REQ-QUEUE-4).
  @Published private(set) var continueQueue: RemotePlayQueue?

  init(
    session: AppSession, player: PlayerController, ownQueues: OwnQueueStore? = nil, defaults: UserDefaults? = nil
  ) {
    self.session = session
    self.player = player
    self.ownQueues = ownQueues
    self.defaults = defaults
    observePlayback()
    observeApplicationLifecycle()
    startPeriodicSaves()
    startPeriodicRefreshes()
  }

  func keepOwnQueueBeforeQuitting() {
    keepOwnQueue()
    ownQueues?.finishWriting()
  }

  /// Writes the queue to disk whoever owns the server's. An account's queue has been put back before, so an empty one
  /// was emptied here.
  private func keepOwnQueue() {
    guard let ownQueues, let account, !session.isSigningOut else { return }
    ownQueues.save(OwnQueue(account: account, player: player))
  }

  /// Puts back the queue this Mac had, paused, before the server is asked. It stays this Mac's alone until it is played
  /// or edited, so the server still holds another client's queue to offer.
  private func restoreOwnQueue() {
    guard player.queue.isEmpty, let account, let kept = ownQueues?.load(account: account),
      var entries = try? session.queueEntries(for: kept.entries.map(\.song))
    else { return }
    for index in entries.indices { entries[index].albumContinuationID = kept.entries[index].albumContinuationID }
    restoredEntryIDs = entries.map(\.id)
    player.replaceQueue(
      entries, startAt: kept.currentIndex, positionSeconds: kept.positionSeconds, startsPlaying: false,
      playlistName: kept.playlistName)
  }

  /// Only what is not saved yet: after the save at a pause another client may have saved a newer queue (ADR-0008).
  func prepareTerminationSave() -> QueueHandoffTerminationSave? {
    guard ownership == .local, player.isPlaying || pauseSavePending, let client = session.client,
      session.activeSessionID != nil
    else { return nil }

    cancelSavePipeline()

    return QueueHandoffTerminationSave(
      client: client,
      snapshot: QueueHandoffSnapshot(
        queue: player.queue,
        currentIndex: player.currentIndex,
        positionSeconds: player.position
      )
    )
  }

  func continuePlaying() {
    guard let queue = continueQueue else { return }
    session.markPlayQueueHandled(queue)
    takeLocalQueueOwnership()
    session.play(
      songs: queue.songs,
      startAt: queue.resolvedCurrentIndex,
      positionMilliseconds: queue.position ?? 0,
      with: player
    )
  }

  /// Not Now: no offer until a client saves its queue again, also after a reconnection or a restart (REQ-QUEUE-4).
  func declineOffer() {
    guard let queue = continueQueue else { return }
    session.markPlayQueueHandled(queue)
    defaults?.set(declinedMark(of: queue), forKey: Self.declinedQueueKey)
    continueQueue = nil
  }

  static let declinedQueueKey = "declined-queue"

  /// Tells the queue and its account apart from others, as a digest: no address, name or song (REQ-PRIV-2).
  private func declinedMark(of queue: RemotePlayQueue) -> String? {
    account.map { OwnQueue.digest("\($0)\n\(queue.handoffIdentity)") }
  }

  private func wasAnswered(_ queue: RemotePlayQueue) -> Bool {
    if session.hasHandledPlayQueue(queue) { return true }
    guard let declined = defaults?.string(forKey: Self.declinedQueueKey) else { return false }
    return declined == declinedMark(of: queue)
  }

  func refreshRemoteQueue() async {
    if let refreshTask {
      await refreshTask.value
      return
    }
    guard !player.isPlaying, !pauseSavePending, let client = session.client,
      let sessionID = session.activeSessionID
    else { return }

    let id = UUID()
    let allowsOwnedQueueRestore = ownership == .awaitingInitialQueue(sessionID)
    refreshID = id
    let task = Task { @MainActor [weak self] in
      let result: RefreshResult
      do {
        result = .success(try await client.playQueue())
      } catch {
        result = .failure
      }
      guard let self, self.refreshID == id, self.session.activeSessionID == sessionID else {
        return
      }
      self.refreshID = nil
      self.refreshTask = nil
      // Without an answer the next read may still restore the queue.
      guard case .success(let queue) = result else { return }
      if allowsOwnedQueueRestore, self.ownership == .awaitingInitialQueue(sessionID) {
        self.ownership = .none
      }
      guard !self.player.isPlaying,
        !self.pauseSavePending
      else { return }
      self.applyRemoteQueue(queue, allowsOwnedQueueRestore: allowsOwnedQueueRestore)
    }
    refreshTask = task
    await task.value
  }

  private func observePlayback() {
    player.$queue
      .map { $0.map(\.sourceID) }
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self else { return }
          guard self.restoredEntryIDs != self.player.queueEntryIDs else { return }
          self.restoredEntryIDs = nil
          self.keepOwnQueue()
          self.takeLocalQueueOwnership()
          self.scheduleSave(
            after: self.player.isPlaying ? .milliseconds(250) : .zero,
            isPauseBoundary: !self.player.isPlaying
          )
        }
      }
      .store(in: &cancellables)

    player.$currentIndex
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self else { return }
          self.keepOwnQueue()
          guard self.ownership == .local, self.player.isPlaying else { return }
          self.scheduleSave(after: .milliseconds(500))
        }
      }
      .store(in: &cancellables)

    player.$isPlaying
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] isPlaying in
        Task { @MainActor [weak self] in
          guard let self else { return }
          self.keepOwnQueue()
          if isPlaying {
            self.pauseSavePending = false
            self.takeLocalQueueOwnership()
            self.scheduleSave(after: .milliseconds(500))
          } else if self.ownership == .local {
            // One final handoff snapshot at the pause boundary. No later paused-state
            // event is permitted to write to the shared server queue.
            self.scheduleSave(after: .zero, isPauseBoundary: true)
          }
        }
      }
      .store(in: &cancellables)

    session.$activeSessionID
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in self?.invalidateForSessionChange() }
      }
      .store(in: &cancellables)

    // The queue goes with the login, also while the server doesn't answer (BP-UI-14), and so do its undo and Not Now.
    session.$isSigningOut
      .filter { $0 }
      .sink { [weak self] _ in
        self?.configuration = nil
        self?.ownQueues?.save(nil)
        self?.player.forgetClearedQueue()
        self?.defaults?.removeObject(forKey: Self.declinedQueueKey)
      }
      .store(in: &cancellables)
  }

  private func observeApplicationLifecycle() {
    NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.scheduleRefresh(after: .milliseconds(250))
        }
      }
      .store(in: &cancellables)

    let workspaceNotifications = NSWorkspace.shared.notificationCenter
    workspaceNotifications.publisher(for: NSWorkspace.didWakeNotification)
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in
          // Give networking a moment to recover after system wake.
          self?.scheduleRefresh(after: .seconds(2))
        }
      }
      .store(in: &cancellables)

    workspaceNotifications.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
      .sink { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.scheduleRefresh(after: .seconds(1))
        }
      }
      .store(in: &cancellables)
  }

  private func startPeriodicSaves() {
    Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(15))
        guard !Task.isCancelled, let self else { return }
        guard self.player.isPlaying else { continue }
        self.keepOwnQueue()
        if self.ownership == .local { self.scheduleSave(after: .zero) }
      }
    }
  }

  private func startPeriodicRefreshes() {
    Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(60))
        guard !Task.isCancelled, let self else { return }
        // Becoming active schedules its own refresh, so a background app need not poll.
        if !self.player.isPlaying, NSApplication.shared.isActive {
          await self.refreshRemoteQueue()
        }
      }
    }
  }

  private func scheduleSave(after delay: Duration, isPauseBoundary: Bool = false) {
    guard ownership == .local else { return }
    if isPauseBoundary {
      pauseSavePending = true
    }
    scheduledSaveTask?.cancel()
    scheduledSaveTask = Task { @MainActor [weak self] in
      if delay > .zero {
        try? await Task.sleep(for: delay)
      }
      guard !Task.isCancelled, let self, self.ownership == .local,
        isPauseBoundary || self.player.isPlaying
      else { return }
      self.enqueueSave(isPauseBoundary: isPauseBoundary)
    }
  }

  private func scheduleRefresh(after delay: Duration) {
    guard !player.isPlaying else { return }
    lifecycleRefreshTask?.cancel()
    lifecycleRefreshTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self, !self.player.isPlaying else { return }
      await self.refreshRemoteQueue()
    }
  }

  private func enqueueSave(isPauseBoundary: Bool) {
    guard let client = session.client, let sessionID = session.activeSessionID else {
      if isPauseBoundary {
        pauseSavePending = false
      }
      return
    }
    pendingRequest = SaveRequest(
      generation: saveGeneration,
      sessionID: sessionID,
      client: client,
      snapshot: QueueHandoffSnapshot(
        queue: player.queue,
        currentIndex: player.currentIndex,
        positionSeconds: player.position
      ),
      isPauseBoundary: isPauseBoundary
    )
    guard saveWorkerTask == nil else { return }
    let workerID = UUID()
    saveWorkerID = workerID
    saveWorkerTask = Task { @MainActor [weak self] in
      await self?.drainPendingSaves(workerID: workerID)
    }
  }

  private func drainPendingSaves(workerID: UUID) async {
    while saveWorkerID == workerID, let request = pendingRequest {
      pendingRequest = nil
      await save(request)
      if request.isPauseBoundary, pendingRequest == nil {
        pauseSavePending = false
      }
    }
    if saveWorkerID == workerID {
      saveWorkerID = nil
      saveWorkerTask = nil
    }
  }

  private func save(_ request: SaveRequest) async {
    var retryDelay = Duration.seconds(1)
    for attempt in 0..<3 {
      guard request.generation == saveGeneration,
        request.sessionID == session.activeSessionID,
        ownership == .local
      else { return }

      do {
        try await request.client.savePlayQueue(
          songIDs: request.snapshot.songIDs,
          currentIndex: request.snapshot.currentIndex,
          positionMilliseconds: request.snapshot.positionMilliseconds
        )
        return
      } catch is CancellationError {
        return
      } catch {
        guard attempt < 2 else { return }
      }

      guard pendingRequest == nil else { return }
      try? await Task.sleep(for: retryDelay)
      retryDelay *= 2
    }
  }

  private func invalidateForSessionChange() {
    cancelSavePipeline()
    cancelRefresh()
    continueQueue = nil
    guard let sessionID = session.activeSessionID else {
      ownership = .none
      return
    }
    ownership = .awaitingInitialQueue(sessionID)
    let previousAccount = account
    // Song addresses carry the login, so a cleared queue plays again only with the same one.
    if configuration != session.configuration { player.forgetClearedQueue() }
    configuration = session.configuration
    // Another account's songs don't play here.
    if previousAccount != nil, previousAccount != account {
      restoredEntryIDs = []
      player.clear()
    }
    // A reconnection while playing leaves the server's queue this Mac's, so its saves go on.
    if previousAccount == account, player.isPlaying { ownership = .local }
    restoreOwnQueue()
    scheduleRefresh(after: .milliseconds(250))
  }

  func applyRemoteQueue(_ queue: RemotePlayQueue?, allowsOwnedQueueRestore: Bool = false) {
    switch queueHandoffDisposition(
      for: queue,
      allowsOwnedQueueRestore: allowsOwnedQueueRestore,
      localQueueIsEmpty: player.queue.isEmpty,
      localPlaybackIsPlaying: player.isPlaying,
      queueWasHandled: queue.map(wasAnswered) ?? false
    ) {
    case .restore:
      guard let queue else { return }
      session.markPlayQueueHandled(queue)
      ownership = .none
      session.play(
        songs: queue.songs,
        startAt: queue.resolvedCurrentIndex,
        positionMilliseconds: queue.position ?? 0,
        startsPlaying: false,
        with: player
      )
      // Kept here, but like the queue from the file not sent back until it is played or edited.
      restoredEntryIDs = player.queueEntryIDs
      keepOwnQueue()
    case .offer:
      cancelSavePipeline()
      ownership = .none
      continueQueue = queue
    case .ignore:
      continueQueue = nil
    }
  }

  private func takeLocalQueueOwnership() {
    ownership = .local
    cancelRefresh()
    continueQueue = nil
  }

  private func cancelSavePipeline() {
    saveGeneration = UUID()
    scheduledSaveTask?.cancel()
    scheduledSaveTask = nil
    pendingRequest = nil
    saveWorkerTask?.cancel()
    saveWorkerTask = nil
    saveWorkerID = nil
    pauseSavePending = false
  }

  private func cancelRefresh() {
    refreshID = nil
    refreshTask?.cancel()
    refreshTask = nil
  }
}
