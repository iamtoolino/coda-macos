import CMpv
import Foundation
import Synchronization

struct PlaybackBackendSnapshot: Sendable {
  var position: Double = 0
  var duration: Double = 0
  var isPlaying = false
  var isBuffering = false
}

enum PlaybackBackendEvent: Sendable {
  case snapshot(PlaybackBackendSnapshot)
  case automaticallyAdvanced
  case unexpectedlyBecameIdle(position: Double, wasPlaying: Bool)
  case finished
  case failed(String)
}

enum MPVFileStartOutcome: Equatable {
  case ignored
  case startedCurrent
  case startedNext
}

struct MPVPlaylistAdvanceTracker {
  private var currentEntryID: Int64?
  private var nextEntryID: Int64?

  mutating func reset(currentEntryID: Int64? = nil, nextEntryID: Int64? = nil) {
    self.currentEntryID = currentEntryID
    self.nextEntryID = nextEntryID
  }

  /// Takes mpv's new next entry. `playingEntryID` is mpv's current entry: when mpv already moved on to the next one
  /// and its end event is still unread, that end must advance to it, so the known next entry stays and this returns
  /// false. The advance then sets the next entry again (REQ-PLAY-2).
  mutating func updateNext(entryID: Int64?, playingEntryID: Int64?) -> Bool {
    if let playingEntryID, playingEntryID != currentEntryID, playingEntryID == nextEntryID { return false }
    nextEntryID = entryID
    return true
  }

  mutating func observeStart(entryID: Int64) -> MPVFileStartOutcome {
    if entryID == currentEntryID {
      return .startedCurrent
    }
    guard entryID == nextEntryID else { return .ignored }
    return .startedNext
  }

  mutating func observeEnd(entryID: Int64) -> Int64? {
    guard entryID == currentEntryID, let nextEntryID else { return nil }
    currentEntryID = nextEntryID
    self.nextEntryID = nil
    return nextEntryID
  }
}

/// mpv reports `time-pos` and `duration` only when they change, so after a file ends every event still carries that
/// file's last values until the next file reports its own. Until then they read 0, so a next song that never starts
/// does not show, or retry from, the previous song's place (REQ-PLAY-6).
struct MPVEndedFileTimes {
  private var position: Double?
  private var duration: Double?

  mutating func fileEnded(position: Double, duration: Double) {
    self.position = position
    self.duration = duration
  }

  mutating func reset() {
    position = nil
    duration = nil
  }

  /// An event's times, each 0 while it is still the ended file's. A new position means the next file plays, so its
  /// length counts from then on even when both files are equally long.
  mutating func times(position: Double, duration: Double) -> (position: Double, duration: Double) {
    if position != self.position { reset() }
    if duration != self.duration { self.duration = nil }
    return (self.position == nil ? position : 0, self.duration == nil ? duration : 0)
  }
}

private func mpvPlaylistEntryID(_ identifier: Int64) -> Int64? {
  identifier >= 0 ? identifier : nil
}

func mpvEndEventMatchesActiveFile(activeID: Int64?, endedID: Int64) -> Bool {
  guard let activeID else { return false }
  return activeID == endedID
}

/// mpv's `playback-restart` names no file. Before the loaded item's `start-file` (which sets `activeID`) it belongs to
/// the previous file and must not mark the new one as ready.
func mpvPlaybackReadyIsForActiveFile(activeID: Int64?) -> Bool {
  activeID != nil
}

@MainActor
protocol PlaybackBackend: AnyObject {
  var name: String { get }
  var hasLoadedItem: Bool { get }
  var eventHandler: ((PlaybackBackendEvent) -> Void)? { get set }

  func load(current: PlaybackBackendItem, next: PlaybackBackendItem?, position: Double, autoplay: Bool)
  /// False when the engine already moved on to the previous next item and its advance is still to come.
  func updateNext(_ next: PlaybackBackendItem?) -> Bool
  func setReplayGain(_ gainDb: Double)
  func play()
  func pause()
  func seek(to seconds: Double)
  func clear()
  func setVolume(_ volume: Double)
  func setMuted(_ muted: Bool)
  func shutdown()
}

extension PlaybackBackend {
  func shutdown() {}
}

@MainActor
enum PlaybackBackendFactory {
  static func make() -> any PlaybackBackend {
    guard let backend = LibMPVPlaybackBackend() else {
      fatalError("Coda could not initialize its embedded libmpv playback engine.")
    }
    return backend
  }
}

@MainActor
private final class LibMPVPlaybackBackend: PlaybackBackend {
  let name = "Embedded libmpv / CoreAudio"
  var eventHandler: ((PlaybackBackendEvent) -> Void)?
  private(set) var hasLoadedItem = false

  private let engine: OpaquePointer
  private var snapshot = PlaybackBackendSnapshot()
  private var playlistAdvanceTracker = MPVPlaylistAdvanceTracker()
  private var endedFileTimes = MPVEndedFileTimes()
  private var activePlaylistEntryID: Int64?
  private var hasExpectedNext = false
  private var isLoadingItem = false
  private var intentionallyStopping = false
  /// Set while a main-actor drain is pending, so a burst of mpv wakeups needs only one hop.
  private nonisolated let drainIsScheduled = Atomic<Bool>(false)

  private nonisolated static let wakeupCallback: CodaMPVWakeupCallback = { context in
    guard let context else { return }
    let backend = Unmanaged<LibMPVPlaybackBackend>.fromOpaque(context).takeUnretainedValue()
    guard backend.drainIsScheduled.compareExchange(
      expected: false, desired: true, ordering: .acquiringAndReleasing
    ).exchanged else { return }
    Task { @MainActor in
      backend.drainEvents()
    }
  }

  init?() {
    guard let engine = coda_mpv_create() else { return nil }
    self.engine = engine
    coda_mpv_set_wakeup_callback(
      engine,
      Self.wakeupCallback,
      Unmanaged.passUnretained(self).toOpaque()
    )
    drainEvents()
  }

  func shutdown() {
    intentionallyStopping = true
    coda_mpv_set_wakeup_callback(engine, nil, nil)
    coda_mpv_destroy(engine)
  }

  func load(current: PlaybackBackendItem, next: PlaybackBackendItem?, position: Double, autoplay: Bool) {
    hasLoadedItem = true
    hasExpectedNext = next != nil
    isLoadingItem = true
    activePlaylistEntryID = nil
    endedFileTimes.reset()
    snapshot = PlaybackBackendSnapshot(position: max(0, position), isPlaying: autoplay)
    eventHandler?(.snapshot(snapshot))

    let playlistState = current.url.absoluteString.withCString { currentURL in
      if let next {
        return next.url.absoluteString.withCString { nextURL in
          coda_mpv_load(engine, currentURL, nextURL, max(0, position), autoplay,
                        current.replayGainDb, next.replayGainDb)
        }
      } else {
        return coda_mpv_load(engine, currentURL, nil, max(0, position), autoplay,
                             current.replayGainDb, 0)
      }
    }
    playlistAdvanceTracker.reset(
      currentEntryID: mpvPlaylistEntryID(playlistState.current_entry_id),
      nextEntryID: mpvPlaylistEntryID(playlistState.next_entry_id)
    )
  }

  func updateNext(_ next: PlaybackBackendItem?) -> Bool {
    let playlistState = withOptionalCString(next?.url.absoluteString) { nextURL in
      coda_mpv_update_next(engine, nextURL, next?.replayGainDb ?? 0)
    }
    let isTaken = playlistAdvanceTracker.updateNext(
      entryID: mpvPlaylistEntryID(playlistState.next_entry_id),
      playingEntryID: mpvPlaylistEntryID(playlistState.current_entry_id)
    )
    if isTaken { hasExpectedNext = next != nil }
    return isTaken
  }

  func play() {
    coda_mpv_set_paused(engine, false)
  }

  func pause() {
    coda_mpv_set_paused(engine, true)
  }

  func seek(to seconds: Double) {
    snapshot.position = max(0, seconds)
    eventHandler?(.snapshot(snapshot))
    coda_mpv_seek(engine, max(0, seconds))
  }

  func clear() {
    intentionallyStopping = true
    coda_mpv_stop(engine)
    intentionallyStopping = false
    hasLoadedItem = false
    hasExpectedNext = false
    isLoadingItem = false
    playlistAdvanceTracker.reset()
    endedFileTimes.reset()
    activePlaylistEntryID = nil
    snapshot = PlaybackBackendSnapshot()
    eventHandler?(.snapshot(snapshot))
  }

  func setVolume(_ volume: Double) {
    coda_mpv_set_volume(engine, min(max(volume, 0), 1))
  }

  func setMuted(_ muted: Bool) {
    coda_mpv_set_muted(engine, muted)
  }

  func setReplayGain(_ gainDb: Double) {
    coda_mpv_set_replay_gain(engine, gainDb)
  }

  private func drainEvents() {
    // Clear before draining: a wakeup that arrives mid-drain schedules another pass.
    drainIsScheduled.store(false, ordering: .releasing)
    var event = CodaMPVEvent(
      type: CODA_MPV_EVENT_NONE,
      playlist_entry_id: 0,
      position: 0,
      duration: 0,
      is_playing: false,
      is_buffering: false,
      is_idle: false
    )
    while coda_mpv_next_event(engine, &event) {
      handle(event)
    }
  }

  private func handle(_ event: CodaMPVEvent) {
    switch event.type {
    case CODA_MPV_EVENT_SNAPSHOT:
      updateSnapshot(from: event)
    case CODA_MPV_EVENT_START_FILE:
      switch playlistAdvanceTracker.observeStart(entryID: event.playlist_entry_id) {
      case .ignored:
        return
      case .startedCurrent:
        activePlaylistEntryID = event.playlist_entry_id
      case .startedNext:
        // Gapless playback may start preparing the next playlist entry before
        // the current entry reaches EOF. Do not advance Coda's queue yet.
        break
      }
    case CODA_MPV_EVENT_END_FILE_EOF:
      guard mpvEndEventMatchesActiveFile(
        activeID: activePlaylistEntryID,
        endedID: event.playlist_entry_id
      ) else { return }
      endedFileTimes.fileEnded(position: event.position, duration: event.duration)
      if hasExpectedNext,
        let nextEntryID = playlistAdvanceTracker.observeEnd(
          entryID: event.playlist_entry_id)
      {
        activePlaylistEntryID = nextEntryID
        eventHandler?(.automaticallyAdvanced)
      } else if !hasExpectedNext {
        hasLoadedItem = false
        isLoadingItem = false
        activePlaylistEntryID = nil
        eventHandler?(.finished)
      }
    case CODA_MPV_EVENT_END_FILE_ERROR:
      guard mpvEndEventMatchesActiveFile(
        activeID: activePlaylistEntryID,
        endedID: event.playlist_entry_id
      ) else { return }
      endedFileTimes.fileEnded(position: event.position, duration: event.duration)
      // mpv would go on to the next entry by itself, but the failed song keeps its place (REQ-PLAY-6).
      coda_mpv_stop(engine)
      playlistAdvanceTracker.reset()
      hasExpectedNext = false
      hasLoadedItem = false
      isLoadingItem = false
      activePlaylistEntryID = nil
      eventHandler?(.failed("libmpv could not play the stream."))
    case CODA_MPV_EVENT_PLAYBACK_READY:
      guard mpvPlaybackReadyIsForActiveFile(activeID: activePlaylistEntryID) else { return }
      hasLoadedItem = true
      isLoadingItem = false
    case CODA_MPV_EVENT_IDLE_CHANGED:
      updateSnapshot(from: event)
      // `load` already marks the item loaded; after a failure this can still report the file mpv went on to.
      if !event.is_idle { return }

      let wasLoaded = hasLoadedItem
      let wasPlaying = snapshot.isPlaying
      snapshot.isPlaying = false
      if !isLoadingItem {
        hasLoadedItem = false
      }
      eventHandler?(.snapshot(snapshot))
      if wasLoaded, !isLoadingItem, !intentionallyStopping {
        eventHandler?(
          .unexpectedlyBecameIdle(position: snapshot.position, wasPlaying: wasPlaying)
        )
      }
    case CODA_MPV_EVENT_SHUTDOWN:
      if !intentionallyStopping {
        eventHandler?(.failed("The embedded libmpv engine shut down unexpectedly."))
      }
    default:
      break
    }
  }

  private func updateSnapshot(from event: CodaMPVEvent) {
    let times = endedFileTimes.times(position: event.position, duration: event.duration)
    snapshot = PlaybackBackendSnapshot(
      position: times.position.isFinite ? max(0, times.position) : 0,
      duration: times.duration.isFinite ? max(0, times.duration) : 0,
      isPlaying: hasLoadedItem && event.is_playing,
      isBuffering: event.is_buffering
    )
    eventHandler?(.snapshot(snapshot))
  }

  private func withOptionalCString<Result>(
    _ value: String?,
    body: (UnsafePointer<CChar>?) -> Result
  ) -> Result {
    guard let value else { return body(nil) }
    return value.withCString(body)
  }
}
