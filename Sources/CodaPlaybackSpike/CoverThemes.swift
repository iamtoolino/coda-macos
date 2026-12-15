import AppKit
import CoreImage
import SwiftUI

/// A cover as its colours need it: the server's cover id, the small rendition that decides its colours and backdrop,
/// and the large one Now Playing shows.
struct CoverReference: Hashable, Sendable {
  let id: String
  let thumbnailURL: URL
  let nowPlayingURL: URL
}

/// What a part of the window is painted with: a cover's palette (the brand's without one) and that cover, blurred, for
/// the backdrop. Views read its colours by role.
struct AccentTheme: Equatable, @unchecked Sendable {
  let palette: AccentPalette
  /// nil draws the backdrop without a cover.
  let cover: CGImage?

  /// Nothing plays and no album is open.
  static let brand = AccentTheme(palette: .brand, cover: nil)

  /// Fills and symbols.
  var fill: Color { palette.raw.color }
  /// Text in the accent.
  var text: Color { palette.text.color }
  /// A glyph or label on `fill`.
  var onFill: Color { palette.onAccent.color }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.palette == rhs.palette && lhs.cover === rhs.cover
  }
}

/// Covers' themes, each made once from the cover's small rendition and kept in memory by cover id, so one cover has
/// one colour everywhere (BP-COL-1).
@MainActor
final class CoverThemes {
  typealias ImageLoader = @MainActor (URL) async -> NSImage?

  private final class Box {
    let theme: AccentTheme
    init(_ theme: AccentTheme) { self.theme = theme }
  }

  private let themes = NSCache<NSString, Box>()
  private var tasks: [String: Task<AccentTheme?, Never>] = [:]
  private let load: ImageLoader

  init(load: @escaping ImageLoader) {
    self.load = load
    themes.countLimit = 64
  }

  /// nil when the cover couldn't be loaded. That is no answer, so nothing is kept and the next call asks again.
  func theme(for cover: CoverReference) async -> AccentTheme? {
    if let box = themes.object(forKey: cover.id as NSString) { return box.theme }
    let task: Task<AccentTheme?, Never>
    if let running = tasks[cover.id] {
      task = running
    } else {
      task = Task { [load] in
        guard let image = await load(cover.thumbnailURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        return await Self.make(from: image)
      }
      tasks[cover.id] = task
    }
    let theme = await task.value
    // Not from a task `removeAll` let go of: that cover may have been replaced.
    if tasks[cover.id] == task {
      tasks[cover.id] = nil
      if let theme { themes.setObject(Box(theme), forKey: cover.id as NSString) }
    }
    return theme
  }

  func removeAll() {
    themes.removeAllObjects()
    tasks.removeAll()
  }

  @concurrent
  nonisolated private static func make(from image: CGImage) async -> AccentTheme {
    AccentTheme(palette: AccentPalette(ArtworkAccentExtraction.accent(from: image)), cover: blurred(image))
  }

  // MARK: Blur

  /// The blurred copy's width. The backdrop draws it at 1.2 × the window's width, so this radius is 72 pt in a
  /// 1440 pt window.
  nonisolated private static let blurredWidth: CGFloat = 96
  nonisolated private static let blurRadius = 72 * blurredWidth / (1_440 * 1.2)
  nonisolated private static let blurContext = CIContext(options: [.cacheIntermediates: false])

  nonisolated private static func blurred(_ image: CGImage) -> CGImage? {
    let scale = blurredWidth / CGFloat(image.width)
    let small = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let output = small.clampedToExtent()
      .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.78])
      .applyingGaussianBlur(sigma: blurRadius)
      .cropped(to: small.extent)
    return blurContext.createCGImage(output, from: small.extent)
  }
}
