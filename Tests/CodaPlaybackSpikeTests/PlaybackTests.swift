import AppKit
import AudioToolbox
import Combine
import Foundation
import Testing

@testable import CodaPlaybackSpike

@Suite("Playback")
@MainActor
struct PlaybackTests {
  @Test("clearing the queue can be undone and redone")
  func clearingTheQueueCanBeUndoneAndRedone() {
    let player = PlayerController(backend: TestPlaybackBackend())
    let undoManager = UndoManager()
    undoManager.groupsByEvent = false
    let entries = (0..<3).map { index in
      QueueEntry(
        sourceID: "song-\(index)",
        url: URL(string: "https://example.test/song-\(index)")!,
        title: "Song \(index)"
      )
    }
    player.replaceQueue(entries, startAt: 1, startsPlaying: false)

    undoManager.beginUndoGrouping()
    player.clearQueue(undoManager: undoManager)
    undoManager.endUndoGrouping()
    #expect(player.queue.isEmpty)
    #expect(undoManager.undoActionName == "Clear Queue")

    undoManager.undo()
    #expect(player.queue.map(\.sourceID) == ["song-0", "song-1", "song-2"])
    #expect(player.currentEntry?.sourceID == "song-1")
    #expect(!player.isPlaying)

    undoManager.redo()
    #expect(player.queue.isEmpty)
  }

  @Test("clearing an empty queue registers nothing to undo")
  func clearingAnEmptyQueueRegistersNoUndo() {
    let player = PlayerController(backend: TestPlaybackBackend())
    let undoManager = UndoManager()
    player.clearQueue(undoManager: undoManager)
    #expect(!undoManager.canUndo)
  }

  @Test("mpv advances Coda only when the current file ends")
  func mpvAdvancesCodaOnlyWhenTheCurrentFileEnds() {
    var tracker = MPVPlaylistAdvanceTracker()
    tracker.reset(currentEntryID: 10, nextEntryID: 11)

    #expect(tracker.observeStart(entryID: 10) == .startedCurrent)
    #expect(tracker.observeStart(entryID: 11) == .startedNext)
    #expect(tracker.observeEnd(entryID: 10) == 11)
    let isTaken = tracker.updateNext(entryID: 12, playingEntryID: 11)
    #expect(isTaken)
    #expect(tracker.observeStart(entryID: 12) == .startedNext)
    #expect(tracker.observeEnd(entryID: 11) == 12)
  }

  @Test("REQ-PLAY-2: an end mpv already passed still advances when the next entry changes before it is read")
  func trackerKeepsThePendingAdvance() {
    var tracker = MPVPlaylistAdvanceTracker()
    tracker.reset(currentEntryID: 10, nextEntryID: 11)

    // mpv moved on to 11; a queue edit puts 12 after it before the end of 10 is read.
    let isEditTaken = tracker.updateNext(entryID: 12, playingEntryID: 11)
    #expect(!isEditTaken)
    #expect(tracker.observeEnd(entryID: 10) == 11)
    // The advance sets the next entry again.
    let isNextTaken = tracker.updateNext(entryID: 13, playingEntryID: 11)
    #expect(isNextTaken)
    #expect(tracker.observeEnd(entryID: 11) == 13)
  }

  @Test("REQ-PLAY-6: an ended file's times read 0 until the engine reports new ones")
  func endedFileTimesReadZero() {
    var times = MPVEndedFileTimes()
    #expect(times.times(position: 12, duration: 200) == (12, 200))
    times.fileEnded(position: 234.5, duration: 235.1)
    #expect(times.times(position: 234.5, duration: 235.1) == (0, 0))
    #expect(times.times(position: 234.5, duration: 251.2) == (0, 251.2))
    #expect(times.times(position: 0.02, duration: 251.2) == (0.02, 251.2))
    // Once reported, a value that equals the old one is the new file's.
    #expect(times.times(position: 234.5, duration: 251.2) == (234.5, 251.2))
    // A next file of the same length: its position counts, and so does the length.
    times.fileEnded(position: 180.3, duration: 180.4)
    #expect(times.times(position: 0.02, duration: 180.4) == (0.02, 180.4))
    times.fileEnded(position: 1, duration: 2)
    times.reset()
    #expect(times.times(position: 1, duration: 2) == (1, 2))
  }

  private func failingQueue() -> [QueueEntry] {
    [("first", 235), ("second", 251)].map { id, seconds in
      QueueEntry(
        sourceID: id, url: URL(string: "https://example.test/\(id)")!, title: id,
        durationSeconds: seconds)
    }
  }

  @Test("REQ-PLAY-6: a next song that cannot start retries from its own beginning")
  func failedNextSongRetriesFromItsStart() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 234, duration: 235, isPlaying: true)))
    backend.emit(.automaticallyAdvanced)
    #expect(player.duration == 251)
    backend.hasLoadedItem = false
    backend.emit(.failed("libmpv could not play the stream."))
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 234, duration: 235, isPlaying: false)))

    #expect(player.errorMessage != nil)
    #expect(player.position == 0)
    #expect(player.duration == 251)
    player.play()
    #expect(backend.loadCalls.last?.url == URL(string: "https://example.test/second"))
    #expect(backend.loadCalls.last?.position == 0)
  }

  @Test("REQ-PLAY-6: a song that fails in its middle retries from there")
  func failedSongRetriesFromItsPlace() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 100, duration: 235, isPlaying: true)))
    backend.hasLoadedItem = false
    backend.emit(.failed("libmpv could not play the stream."))
    backend.emit(.snapshot(PlaybackBackendSnapshot()))

    #expect(player.position == 100)
    player.play()
    #expect(backend.loadCalls.last?.position == 100)
  }

  @Test("REQ-PLAY-6: songs added after a failure leave the failed song in place")
  func addingSongsKeepsTheFailedSong() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 100, duration: 235, isPlaying: true)))
    backend.hasLoadedItem = false
    backend.emit(.failed("libmpv could not play the stream."))
    player.enqueue(failingQueue())
    #expect(player.currentIndex == 0)
    #expect(player.position == 100)
    #expect(player.errorMessage != nil)
    #expect(backend.loadCalls.count == 1)
  }

  @Test("BP-UI-4: a failure beside the song leaves it playing and goes away; a failed song's message stays")
  func reportsAndFailures() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: true)
    #expect(player.isBuffering)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 1, duration: 235, isPlaying: true)))
    #expect(!player.isBuffering)
    player.report(error: CredentialStoreError.notConnected)
    #expect(player.failure?.stopsSong == false)
    #expect(player.isPlaying)
    player.dismissReport()
    #expect(player.failure == nil)
    backend.emit(.failed("libmpv could not play the stream."))
    player.dismissReport()
    #expect(player.failure?.stopsSong == true)
  }

  @Test("REQ-PLAY-2: a next song replaced as the engine moved on is loaded instead of the old one")
  func lateQueueEditLoadsTheNewNextSong() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let third = QueueEntry(
      sourceID: "third", url: URL(string: "https://example.test/third")!, title: "third")
    player.replaceQueue(failingQueue() + [third], startsPlaying: true)
    backend.acceptsNext = false
    player.remove(entryIDs: [player.queue[1].id])
    backend.emit(.automaticallyAdvanced)
    #expect(player.currentEntry?.sourceID == "third")
    #expect(backend.loadCalls.last?.url == third.url)
    #expect(backend.loadCalls.last?.autoplay == true)
  }

  @Test("REQ-PLAY-2: a next song removed as the engine moved on does not play")
  func lateRemovalOfTheNextSongFinishes() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: true)
    backend.acceptsNext = false
    player.remove(entryIDs: [player.queue[1].id])
    backend.emit(.automaticallyAdvanced)
    #expect(player.currentEntry == nil)
    #expect(player.completedPlayback != nil)
    #expect(!backend.hasLoadedItem)
  }

  @Test("REQ-PLAY-7: Play starts a finished queue again from its first song")
  func playRestartsAFinishedQueue() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    #expect(!player.canPlay)
    player.togglePlayback()
    #expect(backend.loadCalls.isEmpty)

    player.replaceQueue(failingQueue(), startAt: 1, startsPlaying: true)
    backend.hasLoadedItem = false
    backend.emit(.finished)
    #expect(player.currentEntry == nil)
    #expect(player.canPlay)
    player.togglePlayback()
    #expect(player.currentIndex == 0)
    #expect(player.isPlaying)
    #expect(backend.loadCalls.last?.url == URL(string: "https://example.test/first"))
    #expect(backend.loadCalls.last?.autoplay == true)
  }

  @Test("REQ-PLAY-7: songs dropped into a finished queue wait there as the current ones, paused")
  func songsInsertedIntoAFinishedQueue() {
    for isDroppedBeforeLast in [true, false] {
      let backend = TestPlaybackBackend()
      let player = PlayerController(backend: backend)
      let queue = failingQueue()
      player.replaceQueue(queue, startAt: queue.count - 1, startsPlaying: true, playlistName: "P")
      backend.hasLoadedItem = false
      backend.emit(.finished)

      let added = failingQueue()
      player.insert(added, before: isDroppedBeforeLast ? queue.last?.id : nil)
      #expect(player.currentEntry?.id == added.first?.id)
      #expect(player.queue.count == queue.count + added.count)
      #expect(!player.isPlaying)
      #expect(backend.loadCalls.last?.url == added.first?.url)
      #expect(backend.loadCalls.last?.autoplay == false)
      #expect(player.playlistName == nil)
    }
  }

  @Test("REQ-QUEUE-5: a place saved at a song's end starts just before that end")
  func savedPlaceAtTheEndStartsBeforeIt() {
    #expect(PlayerController.startPosition(235, durationSeconds: 235) == 233)
    #expect(PlayerController.startPosition(100, durationSeconds: 235) == 100)
    #expect(PlayerController.startPosition(1, durationSeconds: 1) == 0)
    #expect(PlayerController.startPosition(50, durationSeconds: 0) == 50)
    #expect(PlayerController.startPosition(-4, durationSeconds: 235) == 0)
  }

  @Test("a song loaded paused shows the server's length until the engine reports one")
  func pausedSongShowsTheServersLength() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    player.replaceQueue(failingQueue(), startsPlaying: false)
    #expect(player.duration == 235)
    backend.emit(.snapshot(PlaybackBackendSnapshot()))
    #expect(player.duration == 235)
    backend.emit(.snapshot(PlaybackBackendSnapshot(duration: 235.4)))
    #expect(player.duration == 235.4)
  }

  @Test("mpv ignores file starts from a replaced load")
  func mpvIgnoresFileStartsFromAReplacedLoad() {
    var tracker = MPVPlaylistAdvanceTracker()
    tracker.reset(currentEntryID: 10, nextEntryID: 11)
    tracker.reset(currentEntryID: 20, nextEntryID: 21)

    #expect(tracker.observeStart(entryID: 10) == .ignored)
    #expect(tracker.observeEnd(entryID: 10) == nil)
    #expect(tracker.observeStart(entryID: 20) == .startedCurrent)
    #expect(tracker.observeStart(entryID: 21) == .startedNext)
    #expect(tracker.observeEnd(entryID: 20) == 21)
  }

  @Test("late mpv end event cannot finish the incoming file")
  func lateMpvEndEventCannotFinishTheIncomingFile() {
    #expect(mpvEndEventMatchesActiveFile(activeID: 12, endedID: 12))
    #expect(!mpvEndEventMatchesActiveFile(activeID: 12, endedID: 11))
    #expect(!mpvEndEventMatchesActiveFile(activeID: nil, endedID: 11))
    #expect(mpvPlaybackReadyIsForActiveFile(activeID: 12))
    #expect(!mpvPlaybackReadyIsForActiveFile(activeID: nil))
  }

  @Test("automatic backend advance publishes the next queue entry")
  func automaticBackendAdvancePublishesTheNextQueueEntry() {
    let backend = TestPlaybackBackend()
    let first = QueueEntry(
      sourceID: "album-one-last",
      url: URL(string: "https://example.test/album-one-last")!,
      title: "Album One Last", album: "Album One")
    let second = QueueEntry(
      sourceID: "album-two-first",
      url: URL(string: "https://example.test/album-two-first")!,
      title: "Album Two First", album: "Album Two")
    let player = PlayerController(backend: backend)
    player.replaceQueue([first, second], startAt: 0, startsPlaying: true)
    let firstOccurrence = player.playbackOccurrenceID
    backend.emit(.automaticallyAdvanced)

    #expect(player.currentIndex == 1)
    #expect(player.currentEntry?.id == second.id)
    #expect(player.playbackOccurrenceID != firstOccurrence)
    #expect(player.completedPlayback?.sourceID == first.sourceID)
    #expect(player.currentEntry?.album == "Album Two")
    #expect(player.position == 0)
    #expect(player.duration == 0)
    #expect(backend.updatedNextURLs == [nil])
  }

  @Test("REQ-QUEUE-1: a whole new queue is told apart from an edit of the same one")
  func queueReplacements() {
    let player = PlayerController(backend: TestPlaybackBackend())
    let entries = ["first", "second"].map {
      QueueEntry(sourceID: $0, url: URL(string: "https://example.test/\($0)")!, title: $0)
    }
    player.enqueue([entries[0]])
    player.enqueue([entries[1]])
    player.move(entryIDs: [entries[1].id], before: entries[0].id)
    #expect(player.queueReplacements == 0)
    player.replaceQueue(entries, startAt: 1)
    #expect(player.queueReplacements == 1)
    #expect(player.currentEntry?.id == entries[1].id)
  }

  @Test("finishing the queue retains it without an active track")
  func finishingTheQueueRetainsItWithoutAnActiveTrack() {
    let backend = TestPlaybackBackend()
    let entry = QueueEntry(
      sourceID: "finished-track", url: URL(string: "https://example.test/finished-track")!,
      title: "Finished Track")
    let player = PlayerController(backend: backend)
    player.replaceQueue([entry], startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 120, duration: 120, isPlaying: true)))
    backend.emit(.finished)

    #expect(player.queue.map(\.id) == [entry.id])
    #expect(player.currentIndex == nil)
    #expect(player.currentEntry == nil)
    #expect(player.playbackOccurrenceID == nil)
    #expect(player.completedPlayback?.sourceID == entry.sourceID)
    #expect(!player.isPlaying)
    #expect(player.position == 0)
    #expect(player.duration == 0)
  }

  @Test("restored queue loads paused at its saved position")
  func restoredQueueLoadsPausedAtItsSavedPosition() throws {
    let backend = TestPlaybackBackend()
    let entry = QueueEntry(
      sourceID: "restored-track", url: URL(string: "https://example.test/restored-track")!,
      title: "Restored Track", durationSeconds: 87)
    let player = PlayerController(backend: backend)
    player.replaceQueue(
      [entry],
      positionSeconds: 83.25,
      startsPlaying: false
    )

    let load = try #require(backend.loadCalls.last)
    #expect(load.url == entry.url)
    #expect(load.position == 83.25)
    #expect(!load.autoplay)
    #expect(player.position == 83.25)
    #expect(!player.isPlaying)
    #expect(player.completedPlayback == nil)
  }

  @Test("volume level survives player recreation")
  func volumeLevelSurvivesPlayerRecreation() throws {
    let suiteName = "Coda.Tests.Volume.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let firstPlayer = PlayerController(backend: TestPlaybackBackend(), volumeDefaults: defaults)
    firstPlayer.setVolume(0.37)

    let restoredPlayer = PlayerController(backend: TestPlaybackBackend(), volumeDefaults: defaults)
    #expect(abs(restoredPlayer.volume - 0.37) < 0.000_001)
    #expect(!restoredPlayer.isMuted)
  }

  @Test("BP-UI-4: a volume change leaves the views that only show the player alone")
  func volumeIsApart() {
    let player = PlayerController(backend: TestPlaybackBackend())
    var changes = 0
    let watching = player.objectWillChange.sink { changes += 1 }
    player.setVolume(0.4)
    player.toggleMute()
    #expect(player.isMuted)
    #expect(changes == 0)
    withExtendedLifetime(watching) {}
  }

  @Test("nonpersistent players do not alter saved volume")
  func nonpersistentPlayersDoNotAlterSavedVolume() throws {
    let suiteName = "Coda.Tests.NonpersistentVolume.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    defaults.set(0.73, forKey: "playback-volume")

    let diagnosticPlayer = PlayerController(
      backend: TestPlaybackBackend(),
      volumeDefaults: nil
    )
    diagnosticPlayer.setVolume(0)

    let restoredPlayer = PlayerController(backend: TestPlaybackBackend(), volumeDefaults: defaults)
    #expect(abs(restoredPlayer.volume - 0.73) < 0.000_001)
  }

  @Test("playback clock does not invalidate stable player state")
  func playbackClockDoesNotInvalidateStablePlayerState() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let entry = QueueEntry(
      sourceID: "clock-test", url: URL(string: "https://example.test/clock-test")!,
      title: "Clock Test")
    player.replaceQueue([entry], startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 0, duration: 0, isPlaying: true)))

    var playerUpdates = 0
    var timelineUpdates = 0
    let playerToken = player.objectWillChange.sink { playerUpdates += 1 }
    let timelineToken = player.timeline.objectWillChange.sink { timelineUpdates += 1 }
    defer {
      playerToken.cancel()
      timelineToken.cancel()
    }

    backend.emit(.snapshot(PlaybackBackendSnapshot(
      position: 1, duration: 100, isPlaying: true)))
    backend.emit(.snapshot(PlaybackBackendSnapshot(
      position: 1.25, duration: 100, isPlaying: true)))

    #expect(playerUpdates == 0)
    #expect(timelineUpdates == 1)
    #expect(player.position == 1.25)
    #expect(player.duration == 100)
  }

  @Test("previous is available for the first track before position is published")
  func previousIsAvailableForTheFirstTrackBeforePositionIsPublished() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    #expect(!player.canGoPrevious)

    let entry = QueueEntry(
      sourceID: "only", url: URL(string: "https://example.test/only")!, title: "Only")
    player.replaceQueue([entry], startsPlaying: true)
    #expect(player.canGoPrevious)

    backend.emit(.snapshot(PlaybackBackendSnapshot(
      position: 1, duration: 100, isPlaying: true)))
    #expect(player.canGoPrevious)
    player.previous()
    #expect(player.currentIndex == 0)
    #expect(player.position == 0)
    #expect(backend.loadCalls.count == 1)
  }

  @Test("periodic timeline ticks publish only when the displayed second changes")
  func periodicTimelineTicksPublishOnlyWhenTheDisplayedSecondChanges() {
    let timeline = PlaybackTimeline()
    timeline.update(position: 10.1, duration: 200)
    var updates = 0
    let token = timeline.objectWillChange.sink { updates += 1 }
    defer { token.cancel() }

    timeline.update(position: 10.6, duration: 200, publish: false)
    timeline.publishIfDisplayedSecondChanged()
    #expect(updates == 0)
    #expect(timeline.snapshot.position == 10.1)

    timeline.update(position: 11.05, duration: 200, publish: false)
    timeline.publishIfDisplayedSecondChanged()
    #expect(updates == 1)
    #expect(timeline.snapshot.position == 11.05)

    // Explicit publication (seek, pause, track change) is still immediate.
    timeline.update(position: 11.3, duration: 200)
    #expect(updates == 2)
  }

  @Test("playback clock adapts its publication rate to window visibility")
  func playbackClockAdaptsItsPublicationRateToWindowVisibility() {
    #expect(playbackTimelinePublicationInterval(windowIsVisible: true) == .milliseconds(250))
    #expect(playbackTimelinePublicationInterval(windowIsVisible: false) == .seconds(1))
  }

  @Test("reordering the playing album preserves playback identity")
  func reorderingThePlayingAlbumPreservesPlaybackIdentity() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let first = QueueEntry(
      sourceID: "first", url: URL(string: "https://example.test/first")!,
      title: "First", albumID: "A")
    let playing = QueueEntry(
      sourceID: "playing", url: URL(string: "https://example.test/playing")!,
      title: "Playing", albumID: "A")
    let other = QueueEntry(
      sourceID: "other", url: URL(string: "https://example.test/other")!, title: "Other")
    player.replaceQueue([first, playing, other], startAt: 1, startsPlaying: true)
    let playbackOccurrence = player.playbackOccurrenceID
    backend.emit(.snapshot(PlaybackBackendSnapshot(
      position: 31, duration: 120, isPlaying: true)))

    #expect(player.move(entryIDs: [first.id, playing.id], before: nil))
    #expect(player.queue.map(\.id) == [other.id, first.id, playing.id])
    #expect(player.currentEntry?.id == playing.id)
    #expect(player.currentIndex == 2)
    #expect(player.position == 31)
    #expect(player.duration == 120)
    #expect(player.isPlaying)
    #expect(player.playbackOccurrenceID == playbackOccurrence)
    #expect(backend.loadCalls.count == 1)
    #expect(backend.updatedNextURLs == [nil])
  }

  @Test("inserting library entries preserves playback identity")
  func insertingLibraryEntriesPreservesPlaybackIdentity() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let playing = QueueEntry(
      sourceID: "playing", url: URL(string: "https://example.test/playing")!, title: "Playing")
    let last = QueueEntry(
      sourceID: "last", url: URL(string: "https://example.test/last")!, title: "Last")
    let inserted = QueueEntry(
      sourceID: "inserted", url: URL(string: "https://example.test/inserted")!, title: "Inserted")
    player.replaceQueue([playing, last], startAt: 0, startsPlaying: true)
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 22, duration: 90, isPlaying: true)))

    player.insert([inserted], before: last.id)
    #expect(player.queue.map(\.id) == [playing.id, inserted.id, last.id])
    #expect(player.currentEntry?.id == playing.id)
    #expect(player.currentIndex == 0)
    #expect(player.position == 22)
    #expect(player.isPlaying)
    #expect(backend.loadCalls.count == 1)
    #expect(backend.updatedNextURLs.last == inserted.url)
  }

  @Test("unexpected mpv idle reloads a playing item once")
  func unexpectedMpvIdleReloadsAPlayingItemOnce() {
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let entry = QueueEntry(
      sourceID: "one", url: URL(string: "https://example.test/one")!, title: "One")
    player.replaceQueue([entry], positionSeconds: 12, startsPlaying: true)
    let playbackOccurrence = player.playbackOccurrenceID
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 18, duration: 100, isPlaying: true)))
    backend.hasLoadedItem = false
    backend.emit(.unexpectedlyBecameIdle(position: 18, wasPlaying: true))

    #expect(backend.loadCalls.count == 2)
    #expect(backend.loadCalls.last?.url == entry.url)
    #expect(backend.loadCalls.last?.position == 18)
    #expect(backend.loadCalls.last?.autoplay == true)
    #expect(player.currentEntry?.id == entry.id)
    #expect(player.playbackOccurrenceID == playbackOccurrence)
    #expect(player.completedPlayback == nil)
    #expect(player.isPlaying)
  }

  @Test("end-of-track idle recovery completes the outgoing track")
  func endOfTrackIdleRecoveryCompletesTheOutgoingTrack() {
    let backend = TestPlaybackBackend()
    let first = QueueEntry(
      sourceID: "first", url: URL(string: "https://example.test/first")!, title: "First")
    let second = QueueEntry(
      sourceID: "second", url: URL(string: "https://example.test/second")!, title: "Second")
    let player = PlayerController(backend: backend)
    player.replaceQueue([first, second], startsPlaying: true)
    let firstOccurrence = player.playbackOccurrenceID
    backend.emit(.snapshot(PlaybackBackendSnapshot(position: 100, duration: 100, isPlaying: true)))
    backend.hasLoadedItem = false
    backend.emit(.unexpectedlyBecameIdle(position: 100, wasPlaying: true))

    #expect(player.completedPlayback?.sourceID == first.sourceID)
    #expect(player.currentEntry?.id == second.id)
    #expect(player.playbackOccurrenceID != firstOccurrence)
    #expect(backend.loadCalls.last?.url == second.url)
    #expect(backend.loadCalls.last?.position == 0)
    #expect(backend.loadCalls.last?.autoplay == true)
  }

  @Test("manual track changes do not complete playback")
  func manualTrackChangesDoNotCompletePlayback() {
    let backend = TestPlaybackBackend()
    let first = QueueEntry(
      sourceID: "first", url: URL(string: "https://example.test/first")!, title: "First")
    let second = QueueEntry(
      sourceID: "second", url: URL(string: "https://example.test/second")!, title: "Second")
    let player = PlayerController(backend: backend)
    player.replaceQueue([first, second], startsPlaying: true)

    player.play(index: 1)

    #expect(player.currentEntry?.id == second.id)
    #expect(player.completedPlayback == nil)
  }

  @Test("finishing the same track again publishes another completion")
  func finishingTheSameTrackAgainPublishesAnotherCompletion() throws {
    let backend = TestPlaybackBackend()
    let entry = QueueEntry(
      sourceID: "repeat", url: URL(string: "https://example.test/repeat")!, title: "Repeat")
    let player = PlayerController(backend: backend)
    player.replaceQueue([entry], startsPlaying: true)
    backend.emit(.finished)
    let firstCompletion = try #require(player.completedPlayback)

    player.replaceQueue([entry], startsPlaying: true)
    backend.emit(.finished)
    let secondCompletion = try #require(player.completedPlayback)

    #expect(secondCompletion.sourceID == firstCompletion.sourceID)
    #expect(secondCompletion.id != firstCompletion.id)
  }
}
