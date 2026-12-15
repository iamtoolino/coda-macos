import SwiftUI

enum PlaybackCapsuleMetrics {
  static let width: CGFloat = 520
  static let height: CGFloat = 46
  /// Above the page's foot.
  static let bottomInset: CGFloat = 16
  static let cover: CGFloat = 32
  /// The song line over the text column; below it the seek line's strip reaches to the capsule's foot, so a near miss
  /// still seeks.
  static let songLineHeight: CGFloat = 27
  static let seekStripHeight = height - songLineHeight
  static let seekLineCentre: CGFloat = 6.5
  static let volumeCloseDelay: TimeInterval = 3
}

/// The playback controls at the page's foot: one glass capsule with ⏮ ⏯ ⏭, the song over its seek line, and the
/// speaker, whose volume slider takes the song's place. The system has no such control (BP-UI-3); its parts are the
/// system's buttons and slider. A finished queue keeps it, because Play starts again (REQ-PLAY-7).
struct PlaybackCapsule: View {
  @EnvironmentObject private var player: PlayerController
  @State private var showsVolume = false

  var body: some View {
    ZStack {
      if player.canPlay {
        PlaybackCapsuleRow(showsVolume: $showsVolume)
      }
    }
    .frame(maxWidth: .infinity)
    // Over the page, so a failure never moves it.
    .overlay(alignment: .bottom) {
      if let failure = player.failure {
        PlaybackFailureNote(failure: failure, title: player.currentEntry?.title)
          .padding(.bottom, player.canPlay ? PlaybackCapsuleMetrics.height + 8 : 0)
          .task(id: failure) {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { player.dismissReport() }
          }
      }
    }
    .transition(.opacity)
    .animation(.easeInOut(duration: 0.2), value: player.canPlay)
    .animation(.easeInOut(duration: 0.2), value: player.failure)
  }
}

/// A song that can't be played stays the current one (REQ-PLAY-6).
private struct PlaybackFailureNote: View {
  let failure: PlaybackFailure
  let title: String?

  var body: some View {
    Label {
      Text(failureText)
        .lineLimit(1)
        .truncationMode(.middle)
    } icon: {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
    }
    .font(.callout)
    .padding(.horizontal, 14)
    .frame(height: 32)
    .glassEffect(.regular, in: .capsule)
    .frame(maxWidth: PlaybackCapsuleMetrics.width)
    .fixedSize(horizontal: false, vertical: true)
    .help(failure.message)
    .accessibilityElement(children: .combine)
  }

  private var failureText: String {
    guard failure.stopsSong, let title else { return failure.message }
    return "Couldn’t play “\(title)”. Press Play to try again."
  }
}

private struct PlaybackCapsuleRow: View {
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var nowPlaying: NowPlayingPresentationController
  @Environment(ThemeModel.self) private var theme
  @Binding var showsVolume: Bool
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsOn
  @State private var isHovered = false
  @State private var movesVolume = false
  @State private var opensNowPlaying = false
  @State private var previewPosition: Double?

  var body: some View {
    HStack(spacing: 0) {
      PlaybackTransportControls()
      Button { nowPlaying.present() } label: {
        PlaybackCapsuleCover(url: entry?.cover?.thumbnailURL, showsOpener: opensNowPlaying && canOpenNowPlaying)
      }
      .buttonStyle(.plain)
      .help("Show Now Playing")
      .accessibilityLabel("Show Now Playing")
      .onHover { opensNowPlaying = $0 }
      .disabled(!canOpenNowPlaying)
      .padding(.leading, 16)
      .padding(.trailing, 10)
      ZStack {
        if showsVolume {
          PlaybackVolumeSlider(isMoving: $movesVolume)
            .transition(.opacity)
        } else {
          song
            .transition(.opacity)
        }
      }
      .animation(.easeInOut(duration: 0.2), value: showsVolume)
      PlaybackSpeakerButton(showsVolume: $showsVolume)
        .padding(.leading, 12)
    }
    .padding(.leading, 16)
    .padding(.trailing, 14)
    .frame(width: PlaybackCapsuleMetrics.width, height: PlaybackCapsuleMetrics.height)
    .glassEffect(.regular.tint(theme.window.palette.glass.color.opacity(0.4)), in: .capsule)
    .fadesWithTheme(theme.window)
    // Clicks between the buttons stay on the capsule instead of reaching the page under it.
    .contentShape(.interaction, .capsule)
    .onTapGesture {}
    .focusable(false)
    .focusEffectDisabled()
    .onChange(of: player.currentEntry?.id) { previewPosition = nil }
    .onHover { isHovered = $0 }
    .task(id: VolumeUse(isShown: showsVolume, isHeld: isHovered || movesVolume || voiceOverIsOn, volume: player.volume)) {
      guard showsVolume, !isHovered, !movesVolume, !voiceOverIsOn else { return }
      try? await Task.sleep(for: .seconds(PlaybackCapsuleMetrics.volumeCloseDelay))
      if !Task.isCancelled { showsVolume = false }
    }
    .onChange(of: nowPlaying.isPresented) { showsVolume = false }
    .onDisappear { showsVolume = false }
    .background {
      // Esc closes the volume wherever the keyboard is.
      Button("Hide Volume") { showsVolume = false }
        .keyboardShortcut(.cancelAction)
        .disabled(!showsVolume)
        .opacity(0)
        .accessibilityHidden(true)
    }
  }

  /// The volume closes a while after its last use.
  private struct VolumeUse: Equatable {
    let isShown: Bool
    let isHeld: Bool
    let volume: Double
  }

  /// The current song; after the queue's end its first one, where Play starts.
  private var entry: QueueEntry? { player.currentEntry ?? player.queue.first }

  private var canOpenNowPlaying: Bool { player.currentEntry != nil && !nowPlaying.isPresented }

  private var song: some View {
    VStack(spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        PlaybackSongLine(title: entry?.title ?? "", artist: entry?.artist ?? "")
          .frame(maxWidth: .infinity, alignment: .leading)
        PlaybackTimeLabel(timeline: player.timeline, finishedLength: finishedLength, previewPosition: previewPosition)
          .fixedSize()
      }
      .padding(.top, 10)
      .frame(height: PlaybackCapsuleMetrics.songLineHeight, alignment: .top)
      .contentShape(Rectangle())
      .onHover { opensNowPlaying = $0 }
      // Not a second button: the cover is the one accessible "Show Now Playing", and this stays readable text.
      .onTapGesture { if canOpenNowPlaying { nowPlaying.present() } }
      PlaybackSeekBar(
        timeline: player.timeline,
        finishedLength: finishedLength,
        isPlaying: player.isPlaying,
        isBuffering: player.isBuffering,
        songID: player.currentEntry?.id,
        accent: theme.window,
        previewPosition: $previewPosition,
        seek: player.seek
      )
      .frame(height: PlaybackCapsuleMetrics.seekStripHeight)
    }
  }

  /// A finished queue shows its first song's length; nil while a song is loaded.
  private var finishedLength: Double? {
    player.currentEntry == nil ? player.queue.first.map { Double($0.durationSeconds) } : nil
  }
}

/// The enlarge arrows under the pointer, never ▶: the cover opens Now Playing and doesn't play.
private struct PlaybackCapsuleCover: View {
  @Environment(\.colorSchemeContrast) private var contrast
  let url: URL?
  let showsOpener: Bool

  var body: some View {
    ArtworkImage(url: url)
      .overlay {
        if showsOpener {
          CodaCover.shape(for: PlaybackCapsuleMetrics.cover)
            .fill(.black.opacity(contrast == .increased ? 0.55 : 0.42))
            .overlay {
              Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            }
            .transition(.opacity)
        }
      }
      .frame(width: PlaybackCapsuleMetrics.cover, height: PlaybackCapsuleMetrics.cover)
      .animation(.easeOut(duration: 0.15), value: showsOpener)
  }
}

/// The title, and " · artist" only when all of it fits.
private struct PlaybackSongLine: View {
  let title: String
  let artist: String

  var body: some View {
    ViewThatFits(in: .horizontal) {
      if !artist.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
          titleText
          Text(" · \(artist)")
            .font(.system(size: 12))
            .foregroundStyle(CodaInk.secondary)
        }
        .fixedSize()
      }
      titleText
    }
    .lineLimit(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(artist.isEmpty ? title : "\(title), \(artist)")
  }

  private var titleText: some View {
    Text(title)
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(CodaInk.primary)
  }
}

/// "2:36 / 6:48". Its own view, so only it redraws each second.
private struct PlaybackTimeLabel: View {
  @ObservedObject var timeline: PlaybackTimeline
  let finishedLength: Double?
  let previewPosition: Double?

  var body: some View {
    let elapsed = formatDuration(Int(previewPosition ?? (finishedLength == nil ? timeline.snapshot.position : 0)))
    let length = formatDuration(Int(finishedLength ?? timeline.snapshot.duration))
    HStack(spacing: 0) {
      Text(elapsed).foregroundStyle(previewPosition == nil ? CodaInk.secondary : CodaInk.primary)
      Text(" / \(length)").foregroundStyle(CodaInk.tertiary)
    }
    .font(.system(size: 11).monospacedDigit())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(elapsed) of \(length)")
  }
}

// MARK: Buttons

private struct PlaybackTransportControls: View {
  @EnvironmentObject private var player: PlayerController

  var body: some View {
    HStack(spacing: 2) {
      PlaybackGlyphButton(title: "Previous", symbol: "backward.fill", action: player.previous)
        .disabled(!player.canGoPrevious)
      PlaybackGlyphButton(
        title: player.isPlaying ? "Pause" : "Play", symbol: player.isPlaying ? "pause.fill" : "play.fill",
        size: 22, frame: 36, action: player.togglePlayback)
      PlaybackGlyphButton(title: "Next", symbol: "forward.fill", action: player.next)
        .disabled(!player.canGoNext)
    }
  }
}

private struct PlaybackSpeakerButton: View {
  @EnvironmentObject private var player: PlayerController
  @Binding var showsVolume: Bool

  var body: some View {
    PlaybackGlyphButton(title: showsVolume ? "Hide Volume" : "Show Volume", symbol: symbol, size: 14) {
      showsVolume.toggle()
    }
    .opacity(player.isEffectivelyMuted && !showsVolume ? 0.55 : 1)
    .background { if showsVolume { Circle().fill(.white.opacity(0.16)) } }
  }

  private var symbol: String {
    if player.isEffectivelyMuted { return "speaker.slash.fill" }
    if player.volume < 0.34 { return "speaker.wave.1.fill" }
    return player.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
  }
}

private struct PlaybackGlyphButton: View {
  let title: String
  let symbol: String
  var size: CGFloat = 15
  var frame: CGFloat = 28
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: symbol)
        .labelStyle(.iconOnly)
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(.white.opacity(isEnabled ? isHovered ? 1 : 0.85 : 0.3))
        .frame(width: frame, height: frame)
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .help(title)
  }
}

/// Muted, it keeps its level and pales; moving it unmutes.
private struct PlaybackVolumeSlider: View {
  @EnvironmentObject private var player: PlayerController
  @Binding var isMoving: Bool

  var body: some View {
    Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1) { isMoving = $0 }
      .onDisappear { isMoving = false }
      .controlSize(.small)
      .tint(.white.opacity(0.85))
      .opacity(player.isEffectivelyMuted ? 0.5 : 1)
      .accessibilityLabel("Volume")
      .accessibilityValue("\(Int((player.audibleVolume * 100).rounded())) percent")
  }
}
