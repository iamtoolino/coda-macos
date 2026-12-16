import SwiftUI

/// The measures of a page with its cover at the left and a list beside it.
struct DetailPageLayout: Equatable {
  enum Kind { case album, artist, playlist }

  let margin: CGFloat
  let coverSize: CGFloat

  /// `size`: the page's, under the toolbar and above the playback capsule.
  init(_ kind: Kind, size: CGSize) {
    margin = size.width < 640 ? 24 : 40
    let (largest, limit): (CGFloat, CGFloat) =
      switch kind {
      case .album, .playlist: (min(0.42 * (size.width - 2 * margin), size.height - 290), 400)
      case .artist: (min(0.36 * size.width, size.height - 300), 360)
      }
    // Steps of 8, so most of a resize lays out only the text column.
    coverSize = (min(max(largest, 210), limit) / 8).rounded(.down) * 8
  }
}

/// The cover and its facts at the left; the header above the list beside them.
struct DetailPageFrame<Cover: View, Header: View, Content: View>: View {
  let kind: DetailPageLayout.Kind
  /// Told its size.
  @ViewBuilder let cover: (CGFloat) -> Cover
  @ViewBuilder let header: Header
  @ViewBuilder let content: Content

  var body: some View {
    // Measured: the cover's size follows the page's width and height, which no stack or grid can express.
    GeometryReader { geometry in
      let layout = DetailPageLayout(kind, size: geometry.size)
      HStack(alignment: .top, spacing: layout.margin) {
        VStack(alignment: .leading, spacing: 24) { cover(layout.coverSize) }
          .frame(width: layout.coverSize)
          .padding(.leading, layout.margin)
        VStack(alignment: .leading, spacing: 8) {
          header
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, layout.margin)
          content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // The scroll bar stays inside the margin.
            .padding(.trailing, layout.margin - 16)
        }
      }
    }
  }
}

extension View {
  /// The list at the right. The sidebar style has the system's rounded selection and no separators, and insets its
  /// rows: they start under the title.
  func detailPageList(rowHeight: CGFloat) -> some View {
    listStyle(.sidebar)
      .scrollContentBackground(.hidden)
      .environment(\.defaultMinListRowHeight, rowHeight)
      .contentMargins(.bottom, pageFootMargin, for: .scrollContent)
      .padding(.leading, -14)
  }
}

/// Until a page has its content: that it loads, or why it can't.
struct PagePlaceholder: View {
  /// "Artists", as in "Loading Artists…".
  let name: String
  let errorMessage: String?
  let retry: () -> Void

  var body: some View {
    if let errorMessage {
      LibraryErrorView(title: "Couldn't Load \(name)", message: errorMessage, retry: retry)
    } else {
      LibraryLoadingView(label: "Loading \(name)…")
    }
  }
}

/// The large picture of a page.
struct DetailPageCover: View {
  @EnvironmentObject private var session: AppSession
  let artworkID: String?
  let name: String
  let size: CGFloat
  var missingSymbol = "music.note"

  var body: some View {
    ArtworkImage(
      url: session.artworkURL(id: artworkID, purpose: .hero), size: size, interimURL: session.artworkURL(id: artworkID),
      missingSymbol: missingSymbol)
      .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
      .accessibilityElement()
      .accessibilityLabel(name)
      .accessibilityAddTraits(.isImage)
  }
}

/// A small heading in capitals. Its colour is the caller's.
struct CapsHeading: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.system(size: 11, weight: .semibold))
      .tracking(1.1)
      .textCase(.uppercase)
      .lineLimit(1)
      .accessibilityLabel(text)
  }
}

/// One line as large as it fits, down to 28, then two lines at 28.
struct DetailPageTitle: View {
  let text: String
  var largest = 40

  var body: some View {
    ViewThatFits(in: .horizontal) {
      ForEach(Array(stride(from: largest, through: 28, by: -4)), id: \.self) { size in
        title(size: CGFloat(size)).lineLimit(1)
      }
      title(size: 28).lineLimit(2)
    }
    .accessibilityAddTraits(.isHeader)
  }

  private func title(size: CGFloat) -> some View {
    Text(text)
      .font(.system(size: size, weight: .bold))
      .tracking(-0.015 * size)
      .foregroundStyle(CodaInk.primary)
  }
}

/// Play ▾: the button and the other ways to play in one glass capsule. Not `Menu(primaryAction:)`, which draws its own
/// grey bezel and takes neither the glass nor the accent on its symbol (BP-UI-3).
struct PlayMenuButton<MenuItems: View>: View {
  @Environment(ThemeModel.self) private var theme
  let title: String
  let symbol: String
  let help: String
  let action: () -> Void
  @ViewBuilder let menu: MenuItems

  /// A click turns one of these into another, so the button always has room for the widest.
  private static var steadyTitles: [String] { ["Play", "Pause", "Resume"] }

  var body: some View {
    HStack(spacing: 0) {
      Button(action: action) {
        HStack(spacing: 8) {
          Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundStyle(theme.page.fill)
            .fadesWithTheme(theme.page)
            .frame(width: 11)
          ZStack(alignment: .leading) {
            ForEach(Self.steadyTitles, id: \.self) { Text($0).hidden() }
            Text(title)
          }
          .font(.system(size: 13, weight: .semibold))
        }
        .padding(.leading, 13)
        .padding(.trailing, 12)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      .help(help)
      .accessibilityLabel(title)
      Divider()
        .frame(height: 16)
      Menu {
        menu
      } label: {
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(CodaInk.secondary)
          .padding(.leading, 8)
          .padding(.trailing, 10)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .help("More ways to play")
      .accessibilityLabel("More ways to play")
    }
    .buttonStyle(.plain)
    // The window turns focus rings off; these two keep theirs for keyboard navigation.
    .focusEffectDisabled(false)
    .frame(height: 28)
    .glassEffect(.regular.interactive(), in: .capsule)
    .fixedSize()
  }
}

/// Five stars: the pointer previews, a click rates, a click on the same star clears. SwiftUI has no rating control, and
/// `NSLevelIndicator` sets its own size and dims unset stars, which a grey accent makes hard to tell apart (BP-UI-3).
struct RatingStars: View {
  let rating: Int
  let isUpdating: Bool
  let accent: AccentTheme
  let rate: (Int) -> Void
  @State private var hovered: Int?

  var body: some View {
    let shown = hovered ?? rating
    HStack(spacing: 0) {
      ForEach(1...5, id: \.self) { star in
        Button {
          rate(star == rating ? 0 : star)
        } label: {
          Image(systemName: star <= shown ? "star.fill" : "star")
            .foregroundStyle(star <= shown ? accent.fill : CodaInk.quaternary)
            .fadesWithTheme(accent)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .onHover { isInside in
          if isInside {
            hovered = star
          } else if hovered == star {
            hovered = nil
          }
        }
      }
    }
    .font(.system(size: 14))
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .disabled(isUpdating)
    // A disabled star may miss the pointer leaving.
    .onChange(of: isUpdating) { if isUpdating { hovered = nil } }
    .help(rating == 0 ? "Rate this album" : "Click the same star to clear the rating")
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Rating")
    .accessibilityValue(rating == 0 ? "Not rated" : "\(rating) of 5 stars")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment where rating < 5: rate(rating + 1)
      case .decrement where rating > 0: rate(rating - 1)
      default: break
      }
    }
  }
}

/// An album's stars and the heart after them, wherever they can be clicked (BP-UI-6). Off until the album is known.
struct AlbumMarks: View {
  @EnvironmentObject private var session: AppSession
  let album: RemoteAlbum?
  let accent: AccentTheme

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      RatingStars(
        rating: album.flatMap(session.rating(for:)) ?? 0, isUpdating: session.isUpdatingAlbumRating, accent: accent
      ) { rating in
        guard let album else { return }
        Task { await session.updateAlbumRating(rating, forAlbumID: album.id, fallback: album.userRating) }
      }
      FavouriteHeart(isOn: session.favourite(album), accent: accent)
    }
    .disabled(album == nil)
    .fixedSize()
  }
}

private struct FavouriteHeart: View {
  @Binding var isOn: Bool
  let accent: AccentTheme
  @State private var isHovered = false

  var body: some View {
    Toggle(isOn: $isOn) {
      Image(systemName: isOn ? "heart.fill" : "heart")
        .font(.system(size: 14))
        .foregroundStyle(isOn ? accent.fill : isHovered ? CodaInk.secondary : CodaInk.quaternary)
        .fadesWithTheme(accent)
        // A larger click area that takes no room from the row.
        .padding(4)
        .contentShape(Rectangle())
    }
    .toggleStyle(.button)
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .padding(.horizontal, -2)
    .padding(.vertical, -4)
    .onHover { isHovered = $0 }
    .help(isOn ? "Remove this album from the favourites" : "Mark this album as a favourite")
    .accessibilityLabel("Favourite album")
  }
}

/// The genres as capsules and the facts in two columns, as wide as the cover above them.
struct FactsAndTags: View {
  let tags: [String]
  let facts: [AlbumFacts.Fact]

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !tags.isEmpty {
        TagFlow(spacing: 6) {
          ForEach(tags, id: \.self) { tag in
            Text(tag)
              .foregroundStyle(CodaInk.secondary)
              .lineLimit(1)
              .padding(.horizontal, 9)
              .padding(.vertical, 3)
              .background(.white.opacity(0.06), in: .capsule)
          }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Genres: \(tags.joined(separator: ", "))")
      }
      Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 0, verticalSpacing: 5) {
        ForEach(facts, id: \.self) { fact in
          GridRow {
            Text(fact.label)
              .foregroundStyle(CodaInk.tertiary)
              .frame(width: 80, alignment: .leading)
            Text(fact.value)
              .foregroundStyle(CodaInk.primary)
              .monospacedDigit()
              .lineLimit(1)
              .help(fact.value)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
    .font(.system(size: 12))
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Puts its views beside each other and starts a new line when one doesn't fit; SwiftUI has no wrapping row (BP-UI-3).
struct TagFlow: Layout {
  let spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let frames = frames(of: subviews, width: proposal.width ?? .infinity)
    return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (subview, frame) in zip(subviews, frames(of: subviews, width: bounds.width)) {
      subview.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
    }
  }

  private func frames(of subviews: Subviews, width: CGFloat) -> [CGRect] {
    var origin = CGPoint.zero
    return subviews.map { subview in
      let ideal = subview.sizeThatFits(.unspecified)
      // One too long for a line is cut instead of running past it.
      let size = CGSize(width: min(ideal.width, width), height: ideal.height)
      if origin.x > 0, origin.x + size.width > width {
        origin = CGPoint(x: 0, y: origin.y + size.height + spacing)
      }
      defer { origin.x += size.width + spacing }
      return CGRect(origin: origin, size: size)
    }
  }
}

/// How far into an album its saved song is: a wedge of a circle. The system's circular gauge is a ring, and far larger
/// (BP-UI-3).
struct ProgressPie: View {
  let progress: Double
  let size: CGFloat

  var body: some View {
    ZStack {
      Circle().opacity(0.25)
      // A circle half the pie's size, stroked as wide as it is, fills its wedge out to the edge.
      Circle()
        .trim(from: 0, to: min(max(progress, 0.08), 1))
        .stroke(lineWidth: size / 2)
        .frame(width: size / 2, height: size / 2)
        .rotationEffect(.degrees(-90))
    }
    .frame(width: size, height: size)
  }
}
