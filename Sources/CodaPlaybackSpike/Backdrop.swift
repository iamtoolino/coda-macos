import AppKit
import QuartzCore
import SwiftUI

/// One layer behind the whole window, in the window's theme (BP-COL-3). Bottom to top: the window's base, the blurred
/// cover, a big and a small glow in the palette's backdrop colour, a vignette and a diagonal shade. It reads only the
/// theme model, so nothing else redraws it.
struct WindowBackdrop: View {
  @Environment(ThemeModel.self) private var theme

  var body: some View {
    BackdropLayers(theme: theme.window, coverIsStrong: theme.nowPlayingIsPresented)
      .ignoresSafeArea()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// Core Animation layers (BP-UI-3): SwiftUI draws a blurred picture and its gradients again on every step of a window
/// resize; here only the layers' frames change.
private struct BackdropLayers: NSViewRepresentable {
  let theme: AccentTheme
  let coverIsStrong: Bool

  func makeNSView(context: Context) -> BackdropView { BackdropView() }

  func updateNSView(_ view: BackdropView, context: Context) {
    view.show(theme)
    view.setCoverStrong(coverIsStrong)
  }
}

@MainActor
private final class BackdropView: NSView {
  private enum Style {
    static let coverScale: CGFloat = 1.2
    static let coverOpacity: Float = 0.15
    /// Under Now Playing.
    static let strongCoverOpacity: Float = 0.30
    static let bigGlowOpacity = 0.34
    static let smallGlowOpacity = 0.26
    static let smallGlowMiddleOpacity = 0.08
    static let vignetteOpacity = 0.48
  }

  private let content = CALayer()
  private let cover = CALayer()
  private let bigGlow = CAGradientLayer()
  private let smallGlow = CAGradientLayer()
  private let vignette = CAGradientLayer()
  private let diagonal = CAGradientLayer()
  private var shown: AccentTheme?
  private var coverIsStrong = false

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor(CodaWindowMetrics.base).cgColor
    content.masksToBounds = true
    cover.contentsGravity = .resizeAspectFill
    cover.opacity = Style.coverOpacity
    for gradient in [bigGlow, smallGlow, vignette] {
      gradient.type = .radial
    }
    vignette.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(Style.vignetteOpacity).cgColor]
    // Top-leading to bottom-trailing; a layer's unit space has its origin at the bottom left.
    diagonal.startPoint = CGPoint(x: 0, y: 1)
    diagonal.endPoint = CGPoint(x: 1, y: 0)
    diagonal.colors = [
      NSColor.black.withAlphaComponent(0.18).cgColor,
      NSColor(srgbRed: 6 / 255, green: 8 / 255, blue: 10 / 255, alpha: 0.48).cgColor,
      NSColor.black.withAlphaComponent(0.72).cgColor,
    ]
    for sublayer in [cover, bigGlow, smallGlow, vignette, diagonal] {
      content.addSublayer(sublayer)
    }
    layer?.addSublayer(content)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isOpaque: Bool { true }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layoutLayers()
    CATransaction.commit()
  }

  /// Shows `theme` with one cross-fade. The theme carries its blurred cover (`ThemeModel` hands out only whole themes).
  func show(_ theme: AccentTheme) {
    guard theme != shown else { return }
    let fades = shown != nil
    shown = theme
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if fades {
      let transition = CATransition()
      transition.type = .fade
      transition.duration = ThemeModel.crossFadeDuration
      transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      content.add(transition, forKey: "theme")
    }
    cover.contents = theme.cover
    let glow = theme.palette.backdrop
    let k = theme.palette.backdropStrength
    bigGlow.colors = [glow.cgColor(alpha: Style.bigGlowOpacity * k), glow.cgColor(alpha: 0)]
    smallGlow.colors = [
      glow.cgColor(alpha: Style.smallGlowOpacity * k),
      glow.cgColor(alpha: Style.smallGlowMiddleOpacity * k),
      glow.cgColor(alpha: 0),
    ]
    CATransaction.commit()
  }

  /// The cover layer's strength, changed with Now Playing's cross-fade.
  func setCoverStrong(_ strong: Bool) {
    guard strong != coverIsStrong else { return }
    coverIsStrong = strong
    CATransaction.begin()
    CATransaction.setAnimationDuration(NowPlayingPresentationMotion.duration)
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
    cover.opacity = strong ? Style.strongCoverOpacity : Style.coverOpacity
    CATransaction.commit()
  }

  private func layoutLayers() {
    let bounds = self.bounds
    content.frame = bounds
    cover.frame = bounds.insetBy(
      dx: -bounds.width * (Style.coverScale - 1) / 2,
      dy: -bounds.height * (Style.coverScale - 1) / 2)
    for gradient in [bigGlow, smallGlow, vignette, diagonal] {
      gradient.frame = bounds
    }
    let longer = max(bounds.width, bounds.height)
    let shorter = min(bounds.width, bounds.height)
    place(bigGlow, center: CGPoint(x: 0.34, y: 0.46), from: 24, to: 0.72 * longer, stops: 2)
    place(smallGlow, center: CGPoint(x: 0.34, y: 0.36), from: 8, to: 0.48 * longer, stops: 3)
    place(vignette, center: CGPoint(x: 0.50, y: 0.43), from: 0.24 * shorter, to: 0.78 * longer, stops: 2)
  }

  /// A circular radial gradient centred at `center` (from the top left, in unit space) whose evenly spaced stops run
  /// from `startRadius` to `endRadius` points, as SwiftUI's `RadialGradient` draws them.
  private func place(
    _ gradient: CAGradientLayer, center: CGPoint, from startRadius: CGFloat, to endRadius: CGFloat, stops: Int
  ) {
    let size = gradient.bounds.size
    guard size.width > 0, size.height > 0, endRadius > 0 else { return }
    let unitCenter = CGPoint(x: center.x, y: 1 - center.y)
    gradient.startPoint = unitCenter
    gradient.endPoint = CGPoint(x: unitCenter.x + endRadius / size.width, y: unitCenter.y + endRadius / size.height)
    let start = min(startRadius / endRadius, 1)
    gradient.locations = (0..<stops).map { index in
      NSNumber(value: Double(start + (1 - start) * CGFloat(index) / CGFloat(stops - 1)))
    }
  }
}

extension ArtworkColor {
  fileprivate func cgColor(alpha: Double) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }
}
