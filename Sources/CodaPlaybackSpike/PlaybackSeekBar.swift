import AppKit
import SwiftUI

/// The capsule's seek line. Click or drag; it seeks on release. The track and the fill are Core Animation layers, and
/// the fill runs to the song's end by itself: a `Slider` moves only in steps with each time update, and a continuous
/// fill in SwiftUI would redraw every frame (BP-UI-3).
struct PlaybackSeekBar: View {
  @ObservedObject var timeline: PlaybackTimeline
  /// Set after the queue's end, when there is nothing to seek in.
  let finishedLength: Double?
  /// The page's and Now Playing's lines are both always there; the hidden one doesn't run.
  let isShown: Bool
  let isPlaying: Bool
  /// No sound yet, so the line waits.
  let isBuffering: Bool
  /// A drag begun in one song doesn't seek in the next.
  let songID: UUID?
  let accent: AccentTheme
  @Binding var previewPosition: Double?
  let seek: (Double) -> Void
  /// Where the line lies in the strip that takes the pointer.
  var lineCentre = PlaybackCapsuleMetrics.seekLineCentre
  var thickness: CGFloat = 3
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var isHovered = false
  @State private var draggedSongID: UUID?

  private static let knob: CGFloat = 9
  private static let step: Double = 5

  var body: some View {
    // Measured: the pointer's place on the line is a place in the song.
    GeometryReader { geometry in
      let width = max(geometry.size.width, 1)
      let isRunning = isShown && isPlaying && !isBuffering && previewPosition == nil && canSeek
      let position = isRunning ? timeline.playingPosition() : position
      let fraction = duration > 0 ? min(max((previewPosition ?? position) / duration, 0), 1) : 0
      ZStack(alignment: .topLeading) {
        SeekBarLayers(
          fraction: fraction,
          secondsToEnd: isRunning ? max(duration - position, 0) : nil,
          duration: duration,
          fill: NSColor(accent.fill),
          thickness: isActive ? thickness + 2 : thickness,
          fillOpacity: isPlaying || previewPosition != nil || contrast == .increased ? 1 : 0.68,
          trackOpacity: contrast == .increased ? 0.4 : 0.16
        )
        .frame(height: 2 * lineCentre)
        if isActive {
          Circle()
            .fill(.white)
            .frame(width: Self.knob, height: Self.knob)
            .shadow(color: .black.opacity(0.35), radius: 1.5)
            .position(x: min(max(width * fraction, Self.knob / 2), width - Self.knob / 2), y: lineCentre)
            .allowsHitTesting(false)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged {
            if draggedSongID == nil { draggedSongID = songID }
            if canSeek, draggedSongID == songID { previewPosition = place($0.location.x, in: width) }
          }
          .onEnded {
            defer { draggedSongID = nil }
            guard canSeek, draggedSongID == songID else { return }
            previewPosition = nil
            seek(place($0.location.x, in: width))
          })
    }
    .onHover { isHovered = $0 }
    .accessibilityElement()
    .accessibilityLabel("Playback Position")
    .accessibilityValue("\(formatDuration(Int(position))) of \(formatDuration(Int(duration)))")
    .accessibilityAdjustableAction { direction in
      guard canSeek else { return }
      switch direction {
      case .increment: seek(min(position + Self.step, duration))
      case .decrement: seek(max(position - Self.step, 0))
      @unknown default: break
      }
    }
  }

  private var position: Double { finishedLength == nil ? timeline.snapshot.position : 0 }
  private var duration: Double { finishedLength ?? timeline.snapshot.duration }
  private var canSeek: Bool { finishedLength == nil && duration > 0 }
  private var isActive: Bool { canSeek && (isHovered || previewPosition != nil) }

  private func place(_ x: CGFloat, in width: CGFloat) -> Double {
    duration * min(max(x / width, 0), 1)
  }
}

private struct SeekBarLayers: NSViewRepresentable {
  let fraction: Double
  /// Playing: the time the fill takes to the end; nil while paused or dragged.
  let secondsToEnd: Double?
  let duration: Double
  let fill: NSColor
  let thickness: CGFloat
  let fillOpacity: Float
  let trackOpacity: CGFloat

  func makeNSView(context: Context) -> SeekBarLayerView { SeekBarLayerView() }

  func updateNSView(_ view: SeekBarLayerView, context: Context) {
    view.setLook(fill: fill, opacity: fillOpacity, trackOpacity: trackOpacity, thickness: thickness)
    view.setProgress(SeekBarProgress(fraction: fraction, secondsToEnd: secondsToEnd, duration: duration))
  }
}

struct SeekBarProgress: Equatable {
  var fraction: Double
  var secondsToEnd: Double?
  var duration: Double

  /// Where a fill that started here is after `elapsed` seconds.
  func after(_ elapsed: TimeInterval) -> SeekBarProgress {
    guard let secondsToEnd else { return self }
    let done = min(elapsed / max(secondsToEnd, 0.001), 1)
    return SeekBarProgress(
      fraction: fraction + done * (1 - fraction), secondsToEnd: max(secondsToEnd - elapsed, 0), duration: duration)
  }

  /// Both run and agree within a quarter of a second, so the running fill can go on.
  func continues(_ running: SeekBarProgress) -> Bool {
    secondsToEnd != nil && running.secondsToEnd != nil && duration == running.duration
      && abs(fraction - running.fraction) * duration < 0.25
  }
}

private final class SeekBarLayerView: NSView {
  private let track = CALayer()
  private let bar = CALayer()
  private var thickness: CGFloat = 3
  private var progress = SeekBarProgress(fraction: 0, secondsToEnd: nil, duration: 0)
  private var start: CFTimeInterval = 0

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.addSublayer(track)
    layer?.addSublayer(bar)
    bar.anchorPoint = CGPoint(x: 0, y: 0.5)
  }

  required init?(coder: NSCoder) { fatalError("not used") }

  override var isFlipped: Bool { true }

  /// Clicks go to the SwiftUI gesture.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func setLook(fill: NSColor, opacity: Float, trackOpacity: CGFloat, thickness: CGFloat) {
    let trackColor = CGColor(gray: 1, alpha: trackOpacity)
    if track.backgroundColor != trackColor { track.backgroundColor = trackColor }
    if bar.backgroundColor != fill.cgColor {
      CATransaction.begin()
      CATransaction.setAnimationDuration(ThemeModel.crossFadeDuration)
      bar.backgroundColor = fill.cgColor
      CATransaction.commit()
    }
    if bar.opacity != opacity { bar.opacity = opacity }
    if self.thickness != thickness {
      self.thickness = thickness
      needsLayout = true
    }
  }

  func setProgress(_ new: SeekBarProgress) {
    let isStuck = new.secondsToEnd != nil && bar.animation(forKey: "run") == nil
    guard isStuck || !new.continues(progress.after(CACurrentMediaTime() - start)) else { return }
    progress = new
    start = CACurrentMediaTime()
    draw()
  }

  /// Core Animation drops a running fill with its window.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    needsLayout = true
  }

  /// Another width or thickness goes on from where the fill is now.
  override func layout() {
    super.layout()
    progress = progress.after(CACurrentMediaTime() - start)
    start = CACurrentMediaTime()
    draw()
  }

  private func draw() {
    let width = bounds.width
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    track.frame = CGRect(x: 0, y: (bounds.height - thickness) / 2, width: width, height: thickness)
    track.cornerRadius = thickness / 2
    bar.removeAnimation(forKey: "run")
    bar.bounds = CGRect(x: 0, y: 0, width: width * progress.fraction, height: thickness)
    bar.position = CGPoint(x: 0, y: bounds.height / 2)
    bar.cornerRadius = thickness / 2
    if let secondsToEnd = progress.secondsToEnd, secondsToEnd > 0, width > 0 {
      let run = CABasicAnimation(keyPath: "bounds.size.width")
      run.fromValue = width * progress.fraction
      run.toValue = width
      run.duration = secondsToEnd
      run.fillMode = .forwards
      run.isRemovedOnCompletion = false
      bar.add(run, forKey: "run")
    }
    CATransaction.commit()
  }
}
