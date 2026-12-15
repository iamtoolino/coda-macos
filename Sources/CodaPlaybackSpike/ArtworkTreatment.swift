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

struct AlbumMockupHero: View {
  @Environment(ThemeModel.self) private var theme
  @State private var hoveredRating: Int?

  let availableWidth: CGFloat
  let artworkURL: URL?
  let title: String
  let artistCredit: ArtistCredit
  let metadata: String
  let rating: Int?
  let ratingIsUpdating: Bool
  let ratingHighlightTrigger: Int
  let ratingAction: (Int) -> Void
  let artistAction: (String) -> Void
  let playAction: () -> Void
  let queueAction: () -> Void
  let queueDragItem: LibraryQueueDragItem

  var body: some View {
    fluidHero
      .frame(height: metrics.height)
    .frame(maxWidth: .infinity)
  }

  private var fluidHero: some View {
    HStack(alignment: .center, spacing: metrics.spacing) {
      heroArtwork(size: metrics.artworkSize)
      albumInfo
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.leading, metrics.leadingPadding)
    .padding(.trailing, metrics.trailingPadding)
    .padding(.bottom, 10)
  }

  private var metrics: CollectionHeroMetrics {
    CollectionHeroMetrics(width: availableWidth)
  }

  private var albumIdentity: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .font(.system(size: 32, weight: .bold))
        .lineLimit(1)
        .minimumScaleFactor(0.60)
        .allowsTightening(true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)

      ArtistCreditView(credit: artistCredit, openArtist: artistAction)
        .font(.title3)
        .foregroundStyle(theme.page.text)
        .tint(theme.page.text)
        .fadesWithTheme(theme.page)

      Text(metadata)
        .foregroundStyle(.secondary)
    }
  }

  private var ratingStars: some View {
    let displayedRating = hoveredRating ?? max(0, min(rating ?? 0, 5))
    return HStack(spacing: 3) {
      ForEach(1...5, id: \.self) { star in
        Button {
          ratingAction(star)
        } label: {
          Image(systemName: star <= displayedRating ? "star.fill" : "star")
            .contentShape(Rectangle())
            .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .disabled(ratingIsUpdating)
        .onHover { isHovering in
          if isHovering {
            hoveredRating = star
          }
        }
        .help("Rate this album \(star) out of 5")
        .accessibilityLabel("Rate album \(star) out of 5")
      }
    }
    .font(.body)
    .foregroundStyle(theme.page.fill)
    .fadesWithTheme(theme.page)
    .opacity(ratingIsUpdating ? 0.78 : 1)
    .animation(.easeInOut(duration: 0.18), value: ratingIsUpdating)
    .animation(.easeInOut(duration: 0.16), value: rating)
    .ratingPromptEffect(
      trigger: ratingHighlightTrigger,
      accent: theme.page.fill
    )
    .onHover { isHovering in
      if !isHovering {
        hoveredRating = nil
      }
    }
    .accessibilityElement(children: .contain)
  }

  private var albumInfo: some View {
    VStack(alignment: .leading, spacing: 8) {
      albumIdentity

      ratingStars
        .padding(.top, 2)

      controls
        .padding(.top, 8)
    }
  }

  private var controls: some View {
    CollectionPlaybackControls(
      collectionKind: "album",
      playAction: playAction,
      queueAction: queueAction
    )
  }

  @ViewBuilder
  private func heroArtwork(size: CGFloat) -> some View {
    ZStack(alignment: .bottom) {
      Ellipse()
        .fill(Color.black.opacity(0.66))
        .frame(width: size * 0.78, height: 28)
        .blur(radius: 11)
        .offset(y: 12)

      ArtworkImage(url: artworkURL)
        .frame(width: size, height: size)
        .scaleEffect(0.98)
        .shadow(
          color: .black.opacity(CollectionHeroArtworkStyle.shadowOpacity),
          radius: CollectionHeroArtworkStyle.shadowRadius,
          y: CollectionHeroArtworkStyle.shadowY
        )
    }
    .frame(width: size + 30, height: size + 36)
    .draggable(QueueDropItem.library(queueDragItem))
    .dragConfiguration(.codaInternal())
    .help("Drag album to queue")
  }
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

enum FloatingPanelStyle {
  static let transparency = 0.42
  static let darkness = 0.64
  static let border = 0.07
  static let shadow = 0.37
  /// Concentric with the macOS 26 toolbar-window corner (about 26 pt) at the 10 pt window inset.
  static let cornerRadius: CGFloat = 16
  static let materialDarkness = 0.68
  static let tintDarkness = 0.36
  static let tintAccent = 0.05
  static let tintBorder = 0.06

  static let darkOverlayOpacity = darkness * (1 - transparency)
}

/// How a floating panel separates itself from the artwork background behind it.
enum FloatingPanelSurface {
  /// Liquid Glass over a dark wash, for controls such as the playback dock.
  case glass
  /// Blurred material, for panels that float over scrolling library content.
  case material
  /// A translucent darkening of the background, for the docked queue. Nothing scrolls beneath
  /// it, so the artwork tint shows through instead of being flattened by a material.
  case tint

  fileprivate var shadowOpacity: Double {
    switch self {
    case .glass: FloatingPanelStyle.shadow
    case .material: 0.22
    case .tint: 0
    }
  }

  fileprivate var shadowRadius: CGFloat {
    switch self {
    case .glass: 18
    case .material: 12
    case .tint: 0
    }
  }

  fileprivate var shadowY: CGFloat {
    switch self {
    case .glass: 8
    case .material: 5
    case .tint: 0
    }
  }
}

private enum RatingPromptPhase: CaseIterable {
  case resting
  case illuminated
  case settled

  var brightness: Double { self == .illuminated ? 0.10 : 0 }
  var scale: CGFloat { self == .illuminated ? 1.012 : 1 }
  var glowOpacity: Double { self == .illuminated ? 0.20 : 0 }
}

private struct RatingPromptEffectModifier: ViewModifier {
  let trigger: Int
  let accent: Color

  func body(content: Content) -> some View {
    content.phaseAnimator(RatingPromptPhase.allCases, trigger: trigger) { view, phase in
      view
        .brightness(phase.brightness)
        .scaleEffect(phase.scale)
        .shadow(color: accent.opacity(phase.glowOpacity), radius: 6)
    } animation: { phase in
      switch phase {
      case .resting: .linear(duration: 0)
      case .illuminated: .easeOut(duration: 0.14)
      case .settled: .easeInOut(duration: 0.30)
      }
    }
  }
}

struct FloatingPanelModifier: ViewModifier {
  @Environment(\.controlActiveState) private var controlActiveState
  @Environment(ThemeModel.self) private var theme
  let surface: FloatingPanelSurface
  let capsule: Bool

  @ViewBuilder
  func body(content: Content) -> some View {
    if capsule {
      styledPanel(content: content, shape: Capsule())
    } else {
      styledPanel(
        content: content,
        shape: RoundedRectangle(
          cornerRadius: FloatingPanelStyle.cornerRadius,
          style: .continuous
        )
      )
    }
  }

  private var windowIsInactive: Bool {
    controlActiveState == .inactive
  }

  private func styledPanel<S: InsettableShape>(content: Content, shape: S) -> some View {
    content
      .background {
        Group {
          switch surface {
          case .glass:
            shape
              .fill(Color.black.opacity(FloatingPanelStyle.darkOverlayOpacity))
              .glassEffect(.regular, in: shape)
          case .material:
            ZStack {
              shape.fill(.ultraThinMaterial)
              shape.fill(Color.black.opacity(FloatingPanelStyle.materialDarkness))
              shape.fill(theme.window.fill.opacity(windowIsInactive ? 0.012 : 0.040))
            }
          case .tint:
            ZStack {
              shape.fill(Color.black.opacity(FloatingPanelStyle.tintDarkness))
              shape.fill(
                theme.window.fill.opacity(windowIsInactive ? 0.02 : FloatingPanelStyle.tintAccent)
              )
            }
          }
        }
        .fadesWithTheme(theme.window)
        .allowsHitTesting(false)
      }
      .clipShape(shape)
      .overlay {
        Group {
          if surface == .tint {
            shape.strokeBorder(
              Color.white.opacity(FloatingPanelStyle.tintBorder),
              lineWidth: 0.8
            )
          } else {
            shape.strokeBorder(
              LinearGradient(
                colors: [
                  Color.white.opacity(FloatingPanelStyle.border * 1.45),
                  Color.white.opacity(FloatingPanelStyle.border * 0.34),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.8
            )
          }
        }
        .allowsHitTesting(false)
      }
      .shadow(
        color: .black.opacity(surface.shadowOpacity),
        radius: surface.shadowRadius,
        y: surface.shadowY
      )
      .animation(
        .easeInOut(duration: 0.20),
        value: surface == .glass ? .key : controlActiveState
      )
  }
}

extension View {
  func ratingPromptEffect(
    trigger: Int,
    accent: Color
  ) -> some View {
    modifier(RatingPromptEffectModifier(trigger: trigger, accent: accent))
  }

  func floatingPanel(
    surface: FloatingPanelSurface = .glass,
    capsule: Bool = false
  ) -> some View {
    modifier(
      FloatingPanelModifier(
        surface: surface,
        capsule: capsule
      )
    )
  }
}
