import SwiftUI

/// Marks the current track in every track list: sound waves while playing, none while paused (BP-QG-3).
struct CurrentTrackGlyph: View {
  let isPlaying: Bool

  var body: some View {
    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
  }
}

/// Row contents only; selection, playback, dragging and geometry stay with each list.
struct TrackListStandaloneLabel: View {
  let artworkURL: URL?
  let title: String
  let artist: String
  let durationSeconds: Int
  let isCurrent: Bool
  let isPlaying: Bool
  let accent: Color

  var body: some View {
    HStack(spacing: 12) {
      ArtworkImage(url: artworkURL)
        .frame(width: 44, height: 44)
        .overlay {
          // White on a scrim: an accent derived from this very cover would blend into it.
          if isCurrent {
            ZStack {
              CodaCover.shape(for: 44)
                .fill(.black.opacity(0.4))
              CurrentTrackGlyph(isPlaying: isPlaying)
                .font(.callout)
                .foregroundStyle(.white)
            }
          }
        }
      TrackRowLabel(
        title: title,
        artist: artist,
        isCompilation: false,
        titleColor: isCurrent ? accent : .primary,
        titleFont: .body,
        artistFont: .caption,
        alwaysShowsArtist: true
      )
      Spacer(minLength: 4)
      Text(formatDuration(durationSeconds))
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
  }
}
