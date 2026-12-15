import Foundation
import Testing

@testable import CodaPlaybackSpike

struct SeekBarProgressTests {
  private let started = SeekBarProgress(fraction: 0.25, secondsToEnd: 60, duration: 80)

  @Test("BP-UI-4: a running seek line reaches the song's end by itself")
  func runs() {
    #expect(started.after(30) == SeekBarProgress(fraction: 0.625, secondsToEnd: 30, duration: 80))
    #expect(started.after(90) == SeekBarProgress(fraction: 1, secondsToEnd: 0, duration: 80))
    let paused = SeekBarProgress(fraction: 0.25, secondsToEnd: nil, duration: 80)
    #expect(paused.after(30) == paused)
  }

  @Test("BP-UI-4: a time update leaves the running line alone unless the place differs")
  func continues() {
    let running = started.after(30)
    #expect(SeekBarProgress(fraction: 0.6255, secondsToEnd: 29.96, duration: 80).continues(running))
    #expect(!SeekBarProgress(fraction: 0.7, secondsToEnd: 24, duration: 80).continues(running))
    #expect(!SeekBarProgress(fraction: 0.625, secondsToEnd: nil, duration: 80).continues(running))
    #expect(!SeekBarProgress(fraction: 0.625, secondsToEnd: 30, duration: 90).continues(running))
  }

  @Test("BP-UI-4: between time updates the line knows where the playing song is")
  @MainActor
  func playingPosition() {
    let timeline = PlaybackTimeline()
    timeline.update(position: 10, duration: 80)
    #expect(abs(timeline.playingPosition(at: Date(timeIntervalSinceNow: 0.5)) - 10.5) < 0.1)
    #expect(timeline.playingPosition(at: Date(timeIntervalSinceNow: 200)) == 80)
  }
}
