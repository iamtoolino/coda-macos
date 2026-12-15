import SwiftUI

struct CollectionHeroMetrics: Equatable {
  let artworkSize: CGFloat
  let spacing: CGFloat
  let trailingPadding: CGFloat
  let height: CGFloat

  init(width: CGFloat) {
    artworkSize = Self.interpolatedValue(
      for: width, minimum: 188, maximum: 236, from: 430, to: 760)
    spacing = Self.interpolatedValue(
      for: width, minimum: 18, maximum: 26, from: 430, to: 820)
    trailingPadding = Self.interpolatedValue(
      for: width, minimum: 20, maximum: 42, from: 430, to: 900)
    height = max(224, artworkSize + 52)
  }

  /// Puts the visible artwork on the 22 pt content edge used by track lists and grids. The
  /// artwork sits centred in a frame 30 pt wider than the image and is drawn at 98 % scale.
  var leadingPadding: CGFloat {
    22 - 15 - artworkSize * 0.01
  }

  private static func interpolatedValue(
    for width: CGFloat,
    minimum: CGFloat,
    maximum: CGFloat,
    from lowerWidth: CGFloat,
    to upperWidth: CGFloat
  ) -> CGFloat {
    guard upperWidth > lowerWidth else { return maximum }
    let progress = min(max((width - lowerWidth) / (upperWidth - lowerWidth), 0), 1)
    return minimum + ((maximum - minimum) * progress)
  }
}

enum CollectionHeroArtworkStyle {
  static let shadowOpacity = 0.58
  static let shadowRadius: CGFloat = 16
  static let shadowY: CGFloat = 9
}

/// View ▸ Show Album Rating Badges.
let showsAlbumRatingBadgesKey = "shows-album-rating-labels"

enum AlbumRatingBadgeStyle {
  static let size: CGFloat = 24
  static let fontSize: CGFloat = 14
  static let fontWeight = Font.Weight.regular
  static let cornerInset: CGFloat = 4
  static let tintOpacity = 0.35
}

struct CollectionPlaybackControls: View {
  @Environment(ThemeModel.self) private var theme

  let collectionKind: String
  let playAction: () -> Void
  let queueAction: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Button(action: playAction) {
        PlayAlbumQueueIcon()
          .frame(width: 42, height: 42)
          .background(
            theme.page.fill,
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
          )
          .foregroundStyle(theme.page.onFill)
          .fadesWithTheme(theme.page)
      }
      .buttonStyle(.plain)
      .help("Play \(collectionKind)")
      .accessibilityLabel("Play \(collectionKind)")

      Button(action: queueAction) {
        Image(systemName: "text.badge.plus")
          .frame(width: 42, height: 42)
          .glassControl()
      }
      .buttonStyle(.plain)
      .help("Add \(collectionKind) to queue")
      .accessibilityLabel("Add \(collectionKind) to queue")
    }
  }
}

struct PlayAlbumQueueIcon: View {
  var body: some View {
    HStack(spacing: 2.5) {
      Image(systemName: "play.fill")
        .font(.system(size: 12, weight: .semibold))

      VStack(spacing: 2.5) {
        queueLine
        queueLine
        queueLine
      }
    }
    .frame(width: 23, height: 23)
    .accessibilityHidden(true)
  }

  private var queueLine: some View {
    Capsule(style: .continuous)
      .fill(.foreground)
      .frame(width: 7, height: 1.5)
  }
}

extension View {
  func glassControl() -> some View {
    background {
      ZStack {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .fill(Color.white.opacity(0.035))
      }
    }
    .overlay {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7)
    }
  }
}

extension View {
  /// Liquid Glass over a dark wash, for what floats over the page.
  func floatingPanel(in shape: some InsettableShape) -> some View {
    background {
      shape
        .fill(Color.black.opacity(0.37))
        .glassEffect(.regular, in: shape)
        .allowsHitTesting(false)
    }
    .clipShape(shape)
    .overlay {
      shape
        .strokeBorder(
          LinearGradient(
            colors: [Color.white.opacity(0.10), Color.white.opacity(0.024)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 0.8
        )
        .allowsHitTesting(false)
    }
    .shadow(color: .black.opacity(0.37), radius: 18, y: 8)
  }
}
