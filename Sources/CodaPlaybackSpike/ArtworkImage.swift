import SwiftUI

enum CodaCover {
  /// Corners grow with the cover.
  static func cornerRadius(for size: CGFloat) -> CGFloat {
    switch size {
    case ..<48: 4
    case ..<120: 6
    case ..<300: 8
    default: 10
    }
  }

  static func shape(for size: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius(for: size), style: .continuous)
  }
}

/// A picture as a cover: cropped to a square with Coda's corners, and an edge that lets a black cover show on the dark
/// window. Without a picture it is the grey square, with a symbol once the cover is known to be missing.
struct CoverPicture: View {
  let image: NSImage?
  /// The side, which the corners and the symbol follow.
  let size: CGFloat
  var isMissing = false
  var missingSymbol = "music.note"
  /// Artists outside their own page.
  var isCircle = false

  var body: some View {
    let shape = isCircle ? RoundedRectangle(cornerRadius: size / 2, style: .circular) : CodaCover.shape(for: size)
    ZStack {
      if let image {
        Image(nsImage: image)
          .resizable()
          .scaledToFill()
      } else {
        Rectangle().fill(.quaternary)
        if isMissing {
          Image(systemName: missingSymbol)
            .font(.system(size: size * 0.4))
            .foregroundStyle(.tertiary)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
    .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
  }
}

/// The cover at `url`. A cover in memory is there in the first frame, and the picture shown stays while another loads,
/// so a cover never blanks or flickers (REQ-UI-4).
struct ArtworkImage: View {
  let url: URL?
  let size: CGFloat
  /// The same cover in another size, shown while `url` loads if it is in memory.
  var interimURL: URL?
  var missingSymbol = "music.note"
  var isCircle = false
  @ObservedObject private var cache = ArtworkImageCache.shared
  @State private var shown: Shown?
  @State private var missing: Request?

  private struct Shown {
    let url: URL
    let image: NSImage
  }

  private struct Request: Hashable {
    let url: URL?
    let cacheGeneration: Int
  }

  var body: some View {
    let request = Request(url: url, cacheGeneration: cache.generation)
    let isMissing = url == nil || missing == request
    CoverPicture(
      image: isMissing ? nil : url.flatMap(cache.cachedImage(for:)) ?? shown?.image ?? interimURL.flatMap(cache.cachedImage(for:)),
      size: size,
      isMissing: isMissing,
      missingSymbol: missingSymbol,
      isCircle: isCircle
    )
    .task(id: request) {
      guard let url else {
        shown = nil
        missing = nil
        return
      }
      let loaded = await cache.image(for: url)
      guard !Task.isCancelled else { return }
      if let loaded {
        shown = Shown(url: url, image: loaded)
        // Else a cover that failed once would stay missing when the view comes back to it.
        missing = nil
      } else if shown?.url != url {
        // A refresh that fails keeps the picture of the same cover.
        shown = nil
        missing = request
      }
    }
  }
}
