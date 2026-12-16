import SwiftUI

/// What the corner at the lower left of an album's cover says (BP-UI-7).
enum CoverChip: Equatable {
  case playing(Bool)
  /// How far the user got, from 0 to 1.
  case unfinished(Double)

  var accessibilityValue: String {
    switch self {
    case .playing(let isPlaying): isPlaying ? "Playing" : "Paused"
    case .unfinished(let progress): "Unfinished, \(Int((progress * 100).rounded())) percent"
    }
  }
}

/// The marks in words, for a cover that is one element with its button.
func spokenMarks(rating: Int?, chip: CoverChip?, detail: String = "") -> String {
  [chip?.accessibilityValue, rating.map { "Rated \($0)" }, detail.nonEmpty].compactMap { $0 }.joined(separator: ", ")
}

/// The measures of the marks on a cover of 64 and more.
private struct CoverMarkMetrics {
  let chip: CGFloat
  let inset: CGFloat

  init(coverSize: CGFloat) {
    chip = coverSize < 160 ? 16 : 20
    inset = coverSize < 160 ? 5 : 7
  }
}

extension View {
  /// The rating and the chip on an album's cover. Smaller covers than 64 carry none.
  func coverMarks(size: CGFloat, rating: Int?, chip: CoverChip?) -> some View {
    overlay(alignment: .topTrailing) {
      if let rating { RatingBadge(rating: rating, coverSize: size) }
    }
    .overlay(alignment: .bottomLeading) {
      if let chip { CoverChipView(chip: chip, coverSize: size) }
    }
  }

  fileprivate func darkGlass(in shape: some InsettableShape) -> some View {
    background(shape.fill(.black.opacity(0.78)))
      .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
  }
}

/// View ▸ Show Album Rating Badges.
let showsAlbumRatingBadgesKey = "shows-album-rating-labels"

struct RatingBadge: View {
  @AppStorage(showsAlbumRatingBadgesKey) private var showsBadges = true
  let rating: Int
  let coverSize: CGFloat

  var body: some View {
    let metrics = CoverMarkMetrics(coverSize: coverSize)
    if showsBadges {
      Text("\(rating)")
        .font(.system(size: metrics.chip < 20 ? 10 : 12, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.94))
        .frame(width: metrics.chip, height: metrics.chip)
        .darkGlass(in: RoundedRectangle(cornerRadius: metrics.chip * 0.28, style: .continuous))
        .padding(metrics.inset)
        .accessibilityLabel("Rated \(rating)")
    }
  }
}

private struct CoverChipView: View {
  let chip: CoverChip
  let coverSize: CGFloat

  var body: some View {
    let metrics = CoverMarkMetrics(coverSize: coverSize)
    Group {
      switch chip {
      case .playing(let isPlaying):
        CurrentTrackGlyph(isPlaying: isPlaying)
          .font(.system(size: metrics.chip * 0.5, weight: .semibold))
      case .unfinished(let progress):
        ProgressPie(progress: progress, size: (metrics.chip * 0.625).rounded())
      }
    }
    .foregroundStyle(.white.opacity(0.94))
    .frame(width: metrics.chip, height: metrics.chip)
    .darkGlass(in: .circle)
    .padding(metrics.inset)
    .accessibilityElement()
    .accessibilityLabel(chip.accessibilityValue)
  }
}

extension View {
  /// Told when the pointer comes to rest on a cover or its row, and when it leaves, so that what the pointer only passes
  /// stays as it is (BP-DL-10). What `change` shows and hides fades.
  func onPointerRest(_ change: @escaping @MainActor (Bool) -> Void) -> some View { modifier(PointerRest(change: change)) }
}

/// Times the rest itself: `onHover` has no delay of its own.
private struct PointerRest: ViewModifier {
  let change: @MainActor (Bool) -> Void
  @State private var isInside = false

  func body(content: Content) -> some View {
    content
      .onHover { isInside in
        self.isInside = isInside
        if !isInside { withAnimation(Motion.coverRestOut) { change(false) } }
      }
      .task(id: isInside) {
        guard isInside, (try? await Task.sleep(for: Motion.coverRestDelay)) != nil, isInside else { return }
        withAnimation(Motion.coverRestIn) { change(true) }
      }
      // A cover that goes from under the pointer isn't told that the pointer left.
      .onDisappear {
        isInside = false
        change(false)
      }
  }
}

/// ▶ on a cover the pointer rests on, in the chip's corner.
struct CoverPlayButton: View {
  let isShown: Bool
  let coverSize: CGFloat
  let help: String
  let action: () -> Void

  var body: some View {
    let size: CGFloat = coverSize < 180 ? 28 : 36
    // Stays while the button comes and goes: without it the glass changes its tone as it fades.
    GlassEffectContainer {
      if isShown {
        Button(action: action) {
          Image(systemName: "play.fill")
            .font(.system(size: size * 0.4, weight: .semibold))
            .frame(width: size - 12, height: size - 12)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .help(help)
        .padding(coverSize < 96 ? 4 : 8)
      }
    }
    // The cover or its row has a Play action of its own.
    .accessibilityHidden(true)
  }
}

/// ▶ on a cover too small for a corner: the whole cover dims and plays.
struct SmallCoverPlayButton: View {
  let coverSize: CGFloat
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "play.fill")
        .font(.system(size: max(11, (coverSize * 0.28).rounded()), weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: coverSize, height: coverSize)
        .background(.black.opacity(0.45), in: CodaCover.shape(for: coverSize))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
    // Its row has a Play action of its own.
    .accessibilityHidden(true)
  }
}

extension View {
  /// The plate behind a row under the pointer.
  func hoverPlate() -> some View { modifier(HoverPlate()) }
}

private struct HoverPlate: ViewModifier {
  @State private var isHovered = false

  func body(content: Content) -> some View {
    content
      .background {
        if isHovered {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.white.opacity(0.06))
            .padding(.horizontal, -6)
        }
      }
      .onHover { isHovered = $0 }
  }
}
