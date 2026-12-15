import Combine
import Foundation
import MediaPlayer

func playbackTimelinePublicationInterval(windowIsVisible: Bool) -> Duration {
  windowIsVisible ? .milliseconds(250) : .seconds(1)
}

struct CompletedPlayback: Equatable {
  let id = UUID()
  let sourceID: String
  var albumSequence: AlbumSequenceContext? = nil
}

struct PlaybackArtworkQueueContext: Equatable, Sendable {
  let current: QueueEntry?
  let next: QueueEntry?
}

@MainActor
final class PlaybackTimeline: ObservableObject {
  struct Snapshot: Equatable {
    var position: Double = 0
    var duration: Double = 0
  }

  @Published private(set) var snapshot = Snapshot()
  private var latestSnapshot = Snapshot()
  private var latestSampleTime = Date.now
  private var sampleTime = Date.now

  var position: Double { latestSnapshot.position }
  var duration: Double { latestSnapshot.duration }

  func update(position: Double, duration: Double, publish: Bool = true) {
    let replacement = Snapshot(
      position: position,
      duration: duration
    )
    latestSnapshot = replacement
    latestSampleTime = .now
    if publish {
      publishLatest()
    }
  }

  func publishLatest() {
    sampleTime = latestSampleTime
    guard latestSnapshot != snapshot else { return }
    snapshot = latestSnapshot
  }

  /// Where a playing song is now: the published place is up to a second old.
  func playingPosition(at date: Date = .now) -> Double {
    min(snapshot.position + max(0, date.timeIntervalSince(sampleTime)), snapshot.duration)
  }

  /// Periodic ticks publish only when the displayed second changes. Sampling stays at
  /// 4 Hz so the time label changes no later than before, while the redraws in between
  /// (which changed nothing visible) are skipped.
  func publishIfDisplayedSecondChanged() {
    guard Int(latestSnapshot.position) != Int(snapshot.position)
      || Int(latestSnapshot.duration) != Int(snapshot.duration)
    else { return }
    publishLatest()
  }

  func setPosition(_ position: Double) {
    update(
      position: position,
      duration: latestSnapshot.duration
    )
  }

  func reset(position: Double = 0, duration: Double = 0) {
    update(position: position, duration: duration)
  }
}

struct PlaybackFailure: Equatable {
  let message: String
  /// The current song can't be played; else something beside it failed, such as adding songs to the queue.
  let stopsSong: Bool
}

@MainActor
final class PlayerController: ObservableObject {
  private static let storedVolumeKey = "playback-volume"
  private static let replayGainEnabledKey = "playback-replaygain-enabled"

  @Published private(set) var queue: [QueueEntry] = [] {
    didSet {
      queueEntryIDs = queue.map(\.id)
      queueRevision &+= 1
    }
  }
  /// Derived from `queue` once per change so views can observe and read them cheaply.
  private(set) var queueEntryIDs: [UUID] = []
  private(set) var queueRevision = 0
  @Published private(set) var currentIndex: Int?
  @Published private(set) var artworkQueueContext = PlaybackArtworkQueueContext(
    current: nil,
    next: nil
  )
  @Published private(set) var playbackOccurrenceID: UUID?
  @Published private(set) var completedPlayback: CompletedPlayback?
  @Published private(set) var isPlaying = false
  @Published private(set) var status = "Nothing queued"
  @Published private(set) var failure: PlaybackFailure?
  var errorMessage: String? { failure?.message }
  /// Playing as asked, but without sound yet: a song starts or the stream stalls.
  @Published private(set) var isBuffering = false
  @Published private(set) var volume: Double = 1
  @Published private(set) var isMuted = false
  @Published private(set) var replayGainEnabled = false
  @Published private(set) var currentAlbumSequence: AlbumSequenceContext?
  @Published private(set) var currentReplayGainDb: Double = 0
  private var preparedNextContext: AlbumSequenceContext?
  private var preparedNextItem: PlaybackBackendItem?
  /// The next item the engine really holds; differs from `preparedNextItem` when an edit came too late for it.
  private var engineNextItem: PlaybackBackendItem?
  private var hasStartedCurrentOccurrence = false
  @Published private(set) var playbackEngineName = "Unknown"
  /// Counts whole new queues, as opposed to edits of the same one.
  @Published private(set) var queueReplacements = 0
  /// The playlist the queue was started from, also after edits (BP-UI-13).
  private(set) var playlistName: String?

  let timeline = PlaybackTimeline()

  private var backend: any PlaybackBackend
  private let volumeDefaults: UserDefaults?
  private var remoteCommandTokens: [(MPRemoteCommand, Any)] = []
  private var lastAudibleVolume: Double = 1
  private var automaticIdleRecoveryAttempts = 0
  private var automaticIdleRecoveryPosition: Double?
  private var timelinePublicationTask: Task<Void, Never>?
  private var isPlaybackWindowVisible = true

  var position: Double { timeline.position }
  var duration: Double { timeline.duration }

  var currentEntry: QueueEntry? {
    guard let currentIndex, queue.indices.contains(currentIndex) else { return nil }
    return queue[currentIndex]
  }

  var nextEntry: QueueEntry? {
    guard let currentIndex, queue.indices.contains(currentIndex + 1) else { return nil }
    return queue[currentIndex + 1]
  }

  /// Play always has an effect on a queue with songs: a finished queue starts again from its first (REQ-PLAY-7).
  var canPlay: Bool { !queue.isEmpty }

  /// Previous always has an effect on a loaded entry: it restarts the track at the first entry
  /// or after the first few seconds, so it must not depend on the unpublished playback position.
  var canGoPrevious: Bool {
    currentIndex != nil
  }

  var canGoNext: Bool {
    guard let currentIndex else { return false }
    return queue.indices.contains(currentIndex + 1)
  }

  var audibleVolume: Double {
    isMuted ? 0 : volume
  }

  var isEffectivelyMuted: Bool {
    isMuted || volume <= 0.001
  }

  func setPlaybackWindowVisible(_ isVisible: Bool) {
    guard isPlaybackWindowVisible != isVisible else { return }
    isPlaybackWindowVisible = isVisible
    restartTimelinePublicationTask()
  }

  convenience init() {
    self.init(
      backend: PlaybackBackendFactory.make(),
      volumeDefaults: .standard
    )
  }

  init(
    backend: any PlaybackBackend,
    volumeDefaults: UserDefaults? = nil
  ) {
    self.backend = backend
    self.volumeDefaults = volumeDefaults
    replayGainEnabled = volumeDefaults?.bool(forKey: Self.replayGainEnabledKey) ?? false
    if let savedVolume = volumeDefaults?.object(forKey: Self.storedVolumeKey) as? NSNumber {
      let restoredVolume = savedVolume.doubleValue
      if restoredVolume.isFinite {
        volume = min(max(restoredVolume, 0), 1)
      }
    }
    lastAudibleVolume = volume > 0.001 ? volume : 0.25
    playbackEngineName = backend.name
    backend.eventHandler = { [weak self] event in
      self?.handleBackendEvent(event)
    }
    backend.setVolume(volume)
    backend.setMuted(isMuted)
    configureRemoteCommands()
  }

  func enqueue(_ entries: [QueueEntry], startPlayingIfEmpty: Bool = false) {
    guard !entries.isEmpty else { return }
    let oldCount = queue.count
    let wasEmpty = queue.isEmpty
    queue.append(contentsOf: entries)

    if wasEmpty {
      load(index: 0, position: 0, autoplay: startPlayingIfEmpty)
      return
    }

    // Only a finished queue goes on with the new songs; a failed song keeps its place (REQ-PLAY-6).
    if currentIndex == nil {
      forgetFinishedPlaylist()
      load(index: oldCount, position: 0, autoplay: startPlayingIfEmpty)
      return
    }

    synchronizeNextItem()
    publishArtworkQueueContext()
  }

  func insert(_ entries: [QueueEntry], before targetID: UUID?) {
    guard !entries.isEmpty else { return }
    guard !queue.isEmpty else {
      enqueue(entries)
      return
    }

    var updatedQueue = queue
    let insertionIndex = targetID.flatMap { target in
      updatedQueue.firstIndex(where: { $0.id == target })
    } ?? updatedQueue.endIndex
    updatedQueue.insert(contentsOf: entries, at: insertionIndex)
    forgetFinishedPlaylist()
    applyReorderedQueue(updatedQueue)
  }

  /// Songs added after a playlist's end are no longer the playlist (BP-UI-13).
  private func forgetFinishedPlaylist() {
    if currentIndex == nil { playlistName = nil }
  }

  func replaceQueue(
    _ entries: [QueueEntry],
    startAt index: Int = 0,
    positionSeconds: Double = 0,
    startsPlaying: Bool = true,
    playlistName: String? = nil
  ) {
    backend.clear()
    self.playlistName = playlistName
    queue = entries
    guard !entries.isEmpty else {
      resetPublishedState()
      return
    }
    queueReplacements &+= 1

    let boundedIndex = max(0, min(index, entries.count - 1))
    load(
      index: boundedIndex,
      position: max(0, positionSeconds),
      autoplay: startsPlaying
    )
  }

  /// After the current song, which stays where it is.
  func playNext(entryIDs: [UUID]) {
    guard let currentIndex else { return }
    let target = queuePlayNext(entryIDs, order: queueEntryIDs, currentIndex: currentIndex)
    move(entryIDs: target.moving, before: target.before)
  }

  func report(error: Error) {
    failure = PlaybackFailure(message: error.localizedDescription, stopsSong: false)
  }

  /// What didn't stop the song is said once; a song that can't be played keeps its message until Play (REQ-PLAY-6).
  func dismissReport() {
    if failure?.stopsSong == false { failure = nil }
  }

  func play(index: Int) {
    guard queue.indices.contains(index) else { return }
    load(index: index, position: 0, autoplay: true)
  }

  func play() {
    guard let currentIndex else {
      // A finished queue has no current song: Play starts it again (REQ-PLAY-7).
      play(index: 0)
      return
    }
    guard queue.indices.contains(currentIndex) else { return }
    failure = nil
    if backend.hasLoadedItem {
      hasStartedCurrentOccurrence = true
      backend.play()
      isPlaying = true
      status = "Playing"
      restartTimelinePublicationTask()
      updateNowPlayingInfo()
    } else {
      load(index: currentIndex, position: position, autoplay: true)
    }
  }

  func pause() {
    backend.pause()
    isPlaying = false
    status = currentEntry == nil ? "Nothing queued" : "Paused"
    restartTimelinePublicationTask()
    updateNowPlayingInfo()
  }

  func togglePlayback() {
    isPlaying ? pause() : play()
  }

  func setVolume(_ newValue: Double) {
    guard newValue.isFinite else { return }
    let bounded = min(max(newValue, 0), 1)
    volume = bounded
    if bounded > 0.001 {
      lastAudibleVolume = bounded
    }
    isMuted = false
    backend.setMuted(false)
    backend.setVolume(bounded)
    persistVolume()
  }

  func toggleMute() {
    if isEffectivelyMuted {
      if volume <= 0.001 {
        volume = max(lastAudibleVolume, 0.25)
        backend.setVolume(volume)
        persistVolume()
      }
      isMuted = false
      backend.setMuted(false)
    } else {
      lastAudibleVolume = volume
      isMuted = true
      backend.setMuted(true)
    }
  }

  func next() {
    guard let currentIndex, queue.indices.contains(currentIndex + 1) else { return }
    load(index: currentIndex + 1, position: 0, autoplay: isPlaying)
  }

  func previous() {
    guard let currentIndex else { return }
    if position > 3 || currentIndex == 0 {
      seek(to: 0)
    } else {
      load(index: currentIndex - 1, position: 0, autoplay: isPlaying)
    }
  }

  func seek(to seconds: Double) {
    guard seconds.isFinite else { return }
    let bounded = max(0, duration > 0 ? min(seconds, duration) : seconds)
    backend.seek(to: bounded)
    timeline.setPosition(bounded)
    updateNowPlayingInfo()
  }

  func remove(entryIDs: [UUID]) {
    let removedIDs = Set(entryIDs)
    guard !removedIDs.isEmpty, queue.contains(where: { removedIDs.contains($0.id) }) else {
      return
    }

    let oldQueue = queue
    let oldCurrentEntry = currentEntry
    let newQueue = oldQueue.filter { !removedIDs.contains($0.id) }

    guard let oldCurrentEntry, removedIDs.contains(oldCurrentEntry.id) else {
      applyReorderedQueue(newQueue)
      return
    }

    let wasPlaying = isPlaying
    let oldCurrentIndex = oldQueue.firstIndex(where: { $0.id == oldCurrentEntry.id }) ?? 0
    let replacement = oldQueue.dropFirst(oldCurrentIndex + 1).first {
      !removedIDs.contains($0.id)
    } ?? oldQueue.prefix(oldCurrentIndex).last { !removedIDs.contains($0.id) }

    queue = newQueue
    guard let replacement,
      let replacementIndex = newQueue.firstIndex(where: { $0.id == replacement.id })
    else {
      clear()
      return
    }

    load(index: replacementIndex, position: 0, autoplay: wasPlaying)
  }

  @discardableResult
  func move(entryIDs: [UUID], before targetID: UUID?) -> Bool {
    guard let reorderedIDs = reorderedQueueIDs(
      queue.map(\.id), moving: entryIDs, before: targetID)
    else { return false }
    let entriesByID = Dictionary(uniqueKeysWithValues: queue.map { ($0.id, $0) })
    let reordered = reorderedIDs.compactMap { entriesByID[$0] }
    guard reordered.count == queue.count else { return false }
    applyReorderedQueue(reordered)
    return true
  }

  func clear() {
    playlistName = nil
    backend.clear()
    queue.removeAll()
    resetPublishedState()
  }

  /// Everything needed to put a cleared queue back exactly as it was.
  struct QueueSnapshot {
    let entries: [QueueEntry]
    let currentIndex: Int?
    let positionSeconds: Double
    let wasPlaying: Bool
    let playlistName: String?
  }

  /// Clears the queue as one undoable action ("Undo Clear Queue"), so the one-keystroke
  /// clear needs no confirmation.
  func clearQueue(undoManager: UndoManager?) {
    guard !queue.isEmpty else { return }
    let snapshot = QueueSnapshot(
      entries: queue,
      currentIndex: currentIndex,
      positionSeconds: position,
      wasPlaying: isPlaying,
      playlistName: playlistName
    )
    clear()
    undoManager?.registerUndo(withTarget: self) { player in
      MainActor.assumeIsolated { player.restoreQueue(snapshot, undoManager: undoManager) }
    }
    undoManager?.setActionName("Clear Queue")
  }

  private func restoreQueue(_ snapshot: QueueSnapshot, undoManager: UndoManager?) {
    replaceQueue(
      snapshot.entries,
      startAt: snapshot.currentIndex ?? 0,
      positionSeconds: snapshot.positionSeconds,
      startsPlaying: snapshot.wasPlaying,
      playlistName: snapshot.playlistName
    )
    // Registering the clear again while undoing makes it available as Redo.
    undoManager?.registerUndo(withTarget: self) { player in
      MainActor.assumeIsolated { player.clearQueue(undoManager: undoManager) }
    }
    undoManager?.setActionName("Clear Queue")
  }

  func setReplayGainEnabled(_ enabled: Bool) {
    guard replayGainEnabled != enabled else { return }
    replayGainEnabled = enabled
    volumeDefaults?.set(enabled, forKey: Self.replayGainEnabledKey)
    if let currentEntry, backend.hasLoadedItem {
      currentReplayGainDb = ReplayGainPolicy.gainDb(
        enabled: enabled, context: currentAlbumSequence, metadata: currentEntry.replayGain
      )
      backend.setReplayGain(currentReplayGainDb)
      synchronizeNextItem()
    }
  }

  private func playbackItem(at index: Int) -> PlaybackBackendItem? {
    guard queue.indices.contains(index) else { return nil }
    return PlaybackBackendItem(
      url: queue[index].url,
      replayGainDb: ReplayGainPolicy.gainDb(
        enabled: replayGainEnabled,
        context: AlbumSequenceResolver.context(in: queue, at: index),
        metadata: queue[index].replayGain
      )
    )
  }

  private func prepareNextItem(after index: Int) {
    preparedNextContext = AlbumSequenceResolver.context(in: queue, at: index + 1)
    preparedNextItem = playbackItem(at: index + 1)
  }

  private func sendNextItemToEngine() {
    if backend.updateNext(preparedNextItem) { engineNextItem = preparedNextItem }
  }

  private func load(
    index: Int,
    position: Double,
    autoplay: Bool,
    isAutomaticIdleRecovery: Bool = false
  ) {
    guard queue.indices.contains(index) else { return }
    if !isAutomaticIdleRecovery {
      automaticIdleRecoveryAttempts = 0
      automaticIdleRecoveryPosition = nil
    }
    currentIndex = index
    if !isAutomaticIdleRecovery || playbackOccurrenceID == nil {
      playbackOccurrenceID = UUID()
      currentAlbumSequence = AlbumSequenceResolver.context(in: queue, at: index)
      currentReplayGainDb = ReplayGainPolicy.gainDb(
        enabled: replayGainEnabled, context: currentAlbumSequence, metadata: queue[index].replayGain
      )
      hasStartedCurrentOccurrence = autoplay
    }
    prepareNextItem(after: index)
    timeline.reset(
      position: Self.startPosition(position, durationSeconds: queue[index].durationSeconds),
      duration: Double(queue[index].durationSeconds)
    )
    failure = nil
    isPlaying = autoplay
    isBuffering = autoplay
    status = autoplay ? "Playing" : "Ready"
    restartTimelinePublicationTask()
    engineNextItem = preparedNextItem
    backend.load(
      current: PlaybackBackendItem(url: queue[index].url, replayGainDb: currentReplayGainDb),
      next: preparedNextItem,
      position: timeline.position,
      autoplay: autoplay
    )
    updateNowPlayingInfo()
    publishArtworkQueueContext()
  }

  /// How close to a song's end the engine may start it; also covers the duration's rounding to whole seconds.
  static let startEndMarginSeconds = 2.0

  /// Where the engine starts a song asked for at `position`: never in its last seconds. mpv finds no frame to start
  /// from at the very end and fails the load, which a saved queue's place can ask for (REQ-QUEUE-4).
  static func startPosition(_ position: Double, durationSeconds: Int) -> Double {
    let position = max(0, position)
    guard durationSeconds > 0 else { return position }
    return min(position, max(0, Double(durationSeconds) - startEndMarginSeconds))
  }

  /// A song's length as shown: the engine's once it has one, else the server's. mpv does not always report a length
  /// for a song loaded paused until it plays.
  static func displayedDuration(engineSeconds: Double, serverSeconds: Int) -> Double {
    engineSeconds > 0 ? engineSeconds : Double(max(0, serverSeconds))
  }

  private func synchronizeNextItem() {
    guard let currentIndex, backend.hasLoadedItem else { return }
    // A restored/loaded item that has never started can still adopt the edited queue context.
    // Pausing an occurrence that has already played must not unfreeze its decision.
    if !hasStartedCurrentOccurrence, let item = playbackItem(at: currentIndex) {
      currentAlbumSequence = AlbumSequenceResolver.context(in: queue, at: currentIndex)
      if currentReplayGainDb != item.replayGainDb {
        currentReplayGainDb = item.replayGainDb
        backend.setReplayGain(currentReplayGainDb)
      }
    }
    prepareNextItem(after: currentIndex)
    sendNextItemToEngine()
  }

  private func applyReorderedQueue(_ reordered: [QueueEntry]) {
    guard let currentEntry,
      let newCurrentIndex = reordered.firstIndex(where: { $0.id == currentEntry.id })
    else {
      queue = reordered
      if reordered.isEmpty { clear() }
      return
    }

    queue = reordered
    currentIndex = newCurrentIndex
    synchronizeNextItem()
    updateNowPlayingInfo()
    publishArtworkQueueContext()
  }

  private func handleBackendEvent(_ event: PlaybackBackendEvent) {
    switch event {
    case .snapshot(let snapshot):
      guard let currentEntry else { return }
      let previousDuration = duration
      let playingChanged = isPlaying != snapshot.isPlaying
      // After a failure with nothing loaded the engine's times are not this song's. The place stays where playback
      // failed, which is where Play tries again (REQ-PLAY-6).
      if failure?.stopsSong == true, !backend.hasLoadedItem {
        if playingChanged {
          isPlaying = snapshot.isPlaying
          restartTimelinePublicationTask()
          updateNowPlayingInfo()
        }
        return
      }
      let snapshotDuration = Self.displayedDuration(
        engineSeconds: snapshot.duration, serverSeconds: currentEntry.durationSeconds)
      let durationChanged = abs(previousDuration - snapshotDuration) > 0.5
      timeline.update(
        position: snapshot.position,
        duration: snapshotDuration,
        publish: playingChanged || durationChanged || isBuffering != snapshot.isBuffering
      )
      if isBuffering != snapshot.isBuffering { isBuffering = snapshot.isBuffering }
      if playingChanged {
        isPlaying = snapshot.isPlaying
        restartTimelinePublicationTask()
      }
      let newStatus: String
      if snapshot.isBuffering {
        newStatus = "Buffering"
      } else if snapshot.isPlaying {
        newStatus = "Playing"
      } else if failure?.stopsSong != true {
        newStatus = "Paused"
      } else {
        newStatus = status
      }
      if status != newStatus {
        status = newStatus
      }
      if snapshot.isPlaying,
        let recoveryPosition = automaticIdleRecoveryPosition,
        snapshot.position >= recoveryPosition + 1
      {
        automaticIdleRecoveryAttempts = 0
        automaticIdleRecoveryPosition = nil
      }
      if playingChanged || durationChanged {
        updateNowPlayingInfo()
      }

    case .automaticallyAdvanced:
      guard let currentIndex, queue.indices.contains(currentIndex + 1) else {
        // The next song was removed as the engine moved on to it.
        backend.clear()
        handleBackendEvent(.finished)
        return
      }
      publishCurrentPlaybackCompletion()
      let nextIndex = currentIndex + 1
      guard engineNextItem?.url == queue[nextIndex].url else {
        // The next song was replaced as the engine moved on to the old one.
        load(index: nextIndex, position: 0, autoplay: isPlaying)
        return
      }
      automaticIdleRecoveryAttempts = 0
      automaticIdleRecoveryPosition = nil
      self.currentIndex = nextIndex
      playbackOccurrenceID = UUID()
      currentAlbumSequence = preparedNextContext
      currentReplayGainDb = preparedNextItem?.replayGainDb ?? 0
      // An edit that came too late for the engine can have changed the song's gain (REQ-PLAY-4).
      if engineNextItem?.replayGainDb != currentReplayGainDb { backend.setReplayGain(currentReplayGainDb) }
      hasStartedCurrentOccurrence = true
      timeline.reset(duration: Double(queue[nextIndex].durationSeconds))
      failure = nil
      prepareNextItem(after: nextIndex)
      sendNextItemToEngine()
      status = isPlaying ? "Playing" : "Ready"
      restartTimelinePublicationTask()
      updateNowPlayingInfo()
      publishArtworkQueueContext()

    case .unexpectedlyBecameIdle(let lastPosition, let wasPlaying):
      guard let currentIndex, queue.indices.contains(currentIndex) else { return }
      isPlaying = false
      timeline.setPosition(max(position, lastPosition))
      status = "Playback interrupted"
      restartTimelinePublicationTask()
      updateNowPlayingInfo()

      guard wasPlaying, automaticIdleRecoveryAttempts == 0 else { return }
      automaticIdleRecoveryAttempts = 1
      let wasAtTrackEnd = duration > 0 && position >= duration - 1
        && queue.indices.contains(currentIndex + 1)
      let recoveryIndex = wasAtTrackEnd ? currentIndex + 1 : currentIndex
      let recoveryPosition = wasAtTrackEnd ? 0 : position
      if wasAtTrackEnd {
        publishCurrentPlaybackCompletion()
      }
      automaticIdleRecoveryPosition = recoveryPosition
      load(
        index: recoveryIndex,
        position: recoveryPosition,
        autoplay: true,
        isAutomaticIdleRecovery: !wasAtTrackEnd
      )

    case .finished:
      publishCurrentPlaybackCompletion()
      currentIndex = nil
      playbackOccurrenceID = nil
      currentAlbumSequence = nil
      currentReplayGainDb = 0
      preparedNextContext = nil
      preparedNextItem = nil
      hasStartedCurrentOccurrence = false
      isPlaying = false
      timeline.reset()
      isBuffering = false
      status = "Finished"
      failure = nil
      restartTimelinePublicationTask()
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      MPNowPlayingInfoCenter.default().playbackState = .stopped
      publishArtworkQueueContext()

    case .failed(let message):
      isPlaying = false
      failure = PlaybackFailure(message: message, stopsSong: true)
      isBuffering = false
      status = "Playback failed"
      restartTimelinePublicationTask()
      updateNowPlayingInfo()
    }
  }

  private func publishCurrentPlaybackCompletion() {
    guard let currentEntry else { return }
    completedPlayback = CompletedPlayback(
      sourceID: currentEntry.sourceID, albumSequence: currentAlbumSequence
    )
  }

  private func resetPublishedState() {
    currentIndex = nil
    playbackOccurrenceID = nil
    currentAlbumSequence = nil
    currentReplayGainDb = 0
    preparedNextContext = nil
    preparedNextItem = nil
    hasStartedCurrentOccurrence = false
    isPlaying = false
    restartTimelinePublicationTask()
    timeline.reset()
    isBuffering = false
    status = "Nothing queued"
    failure = nil
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped
    publishArtworkQueueContext()
  }

  private func publishArtworkQueueContext() {
    let context = PlaybackArtworkQueueContext(current: currentEntry, next: nextEntry)
    guard artworkQueueContext != context else { return }
    artworkQueueContext = context
  }

  private func persistVolume() {
    volumeDefaults?.set(volume, forKey: Self.storedVolumeKey)
  }

  private func restartTimelinePublicationTask() {
    timelinePublicationTask?.cancel()
    timelinePublicationTask = nil
    timeline.publishLatest()
    guard isPlaying else { return }

    timelinePublicationTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        let interval = playbackTimelinePublicationInterval(
          windowIsVisible: self.isPlaybackWindowVisible
        )
        try? await Task.sleep(for: interval)
        guard !Task.isCancelled, self.isPlaying else { return }
        self.timeline.publishIfDisplayedSecondChanged()
      }
    }
  }

  private func configureRemoteCommands() {
    let commands = MPRemoteCommandCenter.shared()
    registerRemoteCommand(commands.playCommand) { $0.play() }
    registerRemoteCommand(commands.pauseCommand) { $0.pause() }
    registerRemoteCommand(commands.togglePlayPauseCommand) { $0.togglePlayback() }
    registerRemoteCommand(commands.nextTrackCommand) { $0.next() }
    registerRemoteCommand(commands.previousTrackCommand) { $0.previous() }

    commands.changePlaybackPositionCommand.isEnabled = true
    remoteCommandTokens.append(
      (
        commands.changePlaybackPositionCommand,
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
          guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
            return .commandFailed
          }
          Task { @MainActor [weak self] in self?.seek(to: positionEvent.positionTime) }
          return .success
        }
      ))
  }

  private func registerRemoteCommand(
    _ command: MPRemoteCommand,
    action: @escaping @MainActor (PlayerController) -> Void
  ) {
    command.isEnabled = true
    let token = command.addTarget { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        action(self)
      }
      return .success
    }
    remoteCommandTokens.append((command, token))
  }

  private func updateNowPlayingInfo() {
    guard let entry = currentEntry else { return }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: entry.title,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
    ]
    if !entry.artist.isEmpty { info[MPMediaItemPropertyArtist] = entry.artist }
    if !entry.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = entry.album }
    if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
  }
}
