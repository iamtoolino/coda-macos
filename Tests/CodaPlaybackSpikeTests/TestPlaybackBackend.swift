import Foundation

@testable import CodaPlaybackSpike

@MainActor
final class TestPlaybackBackend: PlaybackBackend {
  struct LoadCall {
    let url: URL
    let next: URL?
    let position: Double
    let autoplay: Bool
    let currentItem: PlaybackBackendItem
    let nextItem: PlaybackBackendItem?
  }

  let name = "Test"
  var hasLoadedItem = false
  var eventHandler: ((PlaybackBackendEvent) -> Void)?
  private(set) var loadCalls: [LoadCall] = []
  private(set) var updatedNextURLs: [URL?] = []
  private(set) var updatedNextItems: [PlaybackBackendItem?] = []
  private(set) var replayGains: [Double] = []

  func load(current: PlaybackBackendItem, next: PlaybackBackendItem?, position: Double, autoplay: Bool) {
    hasLoadedItem = true
    loadCalls.append(LoadCall(url: current.url, next: next?.url, position: position,
                              autoplay: autoplay, currentItem: current, nextItem: next))
  }

  var acceptsNext = true

  func updateNext(_ next: PlaybackBackendItem?) -> Bool {
    updatedNextURLs.append(next?.url)
    updatedNextItems.append(next)
    return acceptsNext
  }

  func play() {}
  func pause() {}
  func seek(to seconds: Double) {}

  func clear() {
    hasLoadedItem = false
  }

  func setVolume(_ volume: Double) {}
  func setMuted(_ muted: Bool) {}
  func setReplayGain(_ gainDb: Double) { replayGains.append(gainDb) }

  func emit(_ event: PlaybackBackendEvent) {
    eventHandler?(event)
  }
}

/// Waits up to three seconds for what other tasks bring about.
@MainActor
func waitUntil(_ condition: () -> Bool) async {
  for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}
