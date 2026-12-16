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
  @Binding var showsVolume: Bool

  var body: some View {
    ZStack {
      if player.canPlay {
        PlaybackCapsuleRow(showsVolume: $showsVolume)
      }
    }
    .frame(maxWidth: .infinity)
    .playbackFailureNote(bottomPadding: player.canPlay ? PlaybackCapsuleMetrics.height + 8 : 0)
    .transition(.opacity)
    .animation(.easeInOut(duration: 0.2), value: player.canPlay)
  }
}

extension View {
  /// Over the page's foot, so a failure never moves anything.
  func playbackFailureNote(bottomPadding: CGFloat) -> some View {
    modifier(PlaybackFailureOverlay(bottomPadding: bottomPadding))
  }
}

private struct PlaybackFailureOverlay: ViewModifier {
  @EnvironmentObject private var player: PlayerController
  let bottomPadding: CGFloat

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if let failure = player.failure {
          PlaybackFailureNote(failure: failure, title: player.currentEntry?.title)
            .padding(.bottom, bottomPadding)
            .task(id: failure) {
              try? await Task.sleep(for: .seconds(8))
              if !Task.isCancelled { player.dismissReport() }
            }
        }
      }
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
    // Under Now Playing the volume is the toolbar's.
    .closesVolume($showsVolume, isHeld: isHovered || movesVolume || nowPlaying.isPresented)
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

struct PlaybackTransportControls: View {
  @EnvironmentObject private var player: PlayerController
  var playSize: CGFloat = 22
  var playFrame: CGFloat = 36
  var sideSize: CGFloat = 15
  var sideFrame: CGFloat = 28
  var spacing: CGFloat = 2

  var body: some View {
    HStack(spacing: spacing) {
      PlaybackGlyphButton(
        title: "Previous", symbol: "backward.fill", size: sideSize, frame: sideFrame, action: player.previous)
        .disabled(!player.canGoPrevious)
      PlaybackGlyphButton(
        title: player.isPlaying ? "Pause" : "Play", symbol: player.isPlaying ? "pause.fill" : "play.fill",
        size: playSize, frame: playFrame, action: player.togglePlayback)
      PlaybackGlyphButton(title: "Next", symbol: "forward.fill", size: sideSize, frame: sideFrame, action: player.next)
        .disabled(!player.canGoNext)
    }
  }
}

/// Now Playing's volume in the toolbar: the slider slides in left of the speaker and widens their glass.
struct NowPlayingVolume: View {
  @EnvironmentObject private var nowPlaying: NowPlayingPresentationController
  /// The system dims its own toolbar buttons in an inactive window, not a view with a slider beside the button.
  @Environment(\.appearsActive) private var appearsActive
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var showsVolume: Bool
  let sliderWidth: CGFloat
  @State private var isHovered = false
  @State private var movesVolume = false

  var body: some View {
    HStack(spacing: 0) {
      if showsVolume {
        PlaybackVolumeSlider(isMoving: $movesVolume)
          .frame(width: sliderWidth)
          .padding(.horizontal, 8)
          .transition(.opacity)
      }
      PlaybackSpeakerButton(showsVolume: $showsVolume)
    }
    .padding(.horizontal, 4)
    .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0), value: showsVolume)
    // Laid out with the toolbar, not flying in from its corner, as Now Playing opens.
    .id(nowPlaying.coversQueueColumn)
    .transaction(value: nowPlaying.coversQueueColumn) { $0.disablesAnimations = true; $0.animation = nil }
    .opacity(appearsActive ? 1 : 0.33)
    .onHover { isHovered = $0 }
    // In the library the volume is the capsule's.
    .closesVolume($showsVolume, isHeld: isHovered || movesVolume || !nowPlaying.isPresented)
  }
}

extension View {
  /// The volume closes a while after its last use, and with its place.
  fileprivate func closesVolume(_ showsVolume: Binding<Bool>, isHeld: Bool) -> some View {
    modifier(VolumeCloses(showsVolume: showsVolume, isHeld: isHeld))
  }
}

private struct VolumeCloses: ViewModifier {
  @EnvironmentObject private var player: PlayerController
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsOn
  @Binding var showsVolume: Bool
  let isHeld: Bool

  private struct Use: Equatable {
    let isShown: Bool
    let isHeld: Bool
    let volume: Double
  }

  func body(content: Content) -> some View {
    let isHeld = isHeld || voiceOverIsOn
    content
      .task(id: Use(isShown: showsVolume, isHeld: isHeld, volume: player.volume)) {
        guard showsVolume, !isHeld else { return }
        try? await Task.sleep(for: .seconds(PlaybackCapsuleMetrics.volumeCloseDelay))
        if !Task.isCancelled { showsVolume = false }
      }
      .onDisappear { showsVolume = false }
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
