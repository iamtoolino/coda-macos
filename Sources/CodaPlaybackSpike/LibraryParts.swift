import AppKit
import SwiftUI

// What Home, Artists, Albums and Search are made of.

/// A scrolling page laid out from its width. Measured: how many covers fit, and how large they are, follows from it.
struct LibraryPage<Content: View>: View {
  @ViewBuilder let content: (CGFloat) -> Content
  @State private var scrollerStyle = NSScroller.preferredScrollerStyle

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        content(contentWidth(geometry.size.width))
          .padding(.horizontal, Self.margin(width: geometry.size.width))
          .padding(.bottom, pageFootMargin)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
      scrollerStyle = NSScroller.preferredScrollerStyle
    }
  }

  static func margin(width: CGFloat) -> CGFloat { width < 640 ? 24 : 40 }

  /// Without the margins and a scroll bar that takes room, which SwiftUI doesn't report. In steps of 8, so most of a
  /// resize lays nothing out again.
  private func contentWidth(_ width: CGFloat) -> CGFloat {
    let bar = scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    return max((width - 2 * Self.margin(width: width) - bar) / 8, 25).rounded(.down) * 8
  }
}

/// "ALL ARTISTS 23".
struct CountedHeading: View {
  let title: String
  var count: Int?

  var body: some View {
    HStack(spacing: 6) {
      CapsHeading(title)
        .foregroundStyle(CodaInk.secondary)
        .fixedSize()
      if let count {
        Text(count.formatted())
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(CodaInk.quaternary)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// A heading and one page of its items; ‹ › turn the page. Not a sideways scroll view, whose resting place can cut a
/// cover and which would take the trackpad swipe from Back and Forward (BP-UI-3).
struct PagedSection<Content: View>: View {
  let title: String
  /// Names the item under the pointer.
  var readout: String?
  let count: Int
  let pageSize: Int
  /// How far the content draws past its frame, as a shadow does.
  var bleed: CGFloat = 8
  @ViewBuilder let content: (Range<Int>) -> Content
  @State private var page = 0
  @State private var isForward = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let pages = max(1, (count + pageSize - 1) / pageSize)
    let page = min(page, pages - 1)
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        CountedHeading(title: title)
        if let readout {
          Text(readout)
            .font(.system(size: 11))
            .foregroundStyle(CodaInk.tertiary)
            .lineLimit(1)
            .accessibilityHidden(true)
        }
        Spacer(minLength: 8)
        if pages > 1 {
          HStack(spacing: 6) {
            turnButton("chevron.left", "Previous Page", to: page - 1, isEnabled: page > 0)
            turnButton("chevron.right", "Next Page", to: page + 1, isEnabled: page < pages - 1)
          }
        }
      }
      .frame(height: 24)
      content(page * pageSize..<min(count, (page + 1) * pageSize))
        .id(page)
        .transition(reduceMotion ? .opacity : slide)
        .padding(bleed)
        // The page that turns ends at the section's edges.
        .clipped()
        .padding(-bleed)
    }
  }

  private var slide: AnyTransition {
    .asymmetric(
      insertion: .move(edge: isForward ? .trailing : .leading).combined(with: .opacity),
      removal: .move(edge: isForward ? .leading : .trailing).combined(with: .opacity))
  }

  private func turnButton(_ symbol: String, _ label: String, to target: Int, isEnabled: Bool) -> some View {
    Button {
      isForward = target > page
      withAnimation(.easeOut(duration: 0.26)) { page = target }
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(isEnabled ? 0.65 : 0.2))
        .frame(width: 26, height: 26)
        .background(.white.opacity(isEnabled ? 0.07 : 0), in: .circle)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .disabled(!isEnabled)
    .help(label)
    .accessibilityLabel("\(label), \(title)")
  }
}

/// A page of covers in rows; the places after the last cover stay empty.
struct CoverRows<Item: Identifiable, Cover: View>: View {
  let items: ArraySlice<Item>
  let rows: Int
  let columns: Int
  let size: CGFloat
  let columnGap: CGFloat
  let rowGap: CGFloat
  @ViewBuilder let cover: (Item) -> Cover

  var body: some View {
    Grid(horizontalSpacing: columnGap, verticalSpacing: rowGap) {
      ForEach(0..<rows, id: \.self) { row in
        GridRow {
          ForEach(0..<columns, id: \.self) { column in
            if let item = items[safe: items.startIndex + row * columns + column] {
              cover(item)
            } else {
              Color.clear.frame(width: size, height: size)
            }
          }
        }
      }
    }
  }
}

/// An album's cover: a click opens the album, ▶ plays it, with the album's marks, menu and drag (BP-UI-5, BP-UI-7).
struct AlbumCoverButton: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  let album: RemoteAlbum
  let size: CGFloat
  var showsRating = true
  /// Where the user left the album: shown as a pie, and ▶ goes on from there.
  var unfinished: AlbumResumeCoordinator.Place?
  /// Told when the pointer comes and goes.
  var hover: (Bool) -> Void = { _ in }
  @State private var isHovered = false

  var body: some View {
    let isCurrent = player.currentEntry?.albumID == album.id
    let unfinished = isCurrent ? nil : unfinished
    let chip: CoverChip? = isCurrent ? .playing(player.isPlaying) : unfinished.map { .unfinished($0.point.progress) }
    let rating = session.rating(for: album)
    Button(action: open) {
      ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: size > 96 ? .standard : .small))
        .frame(width: size, height: size)
        .coverMarks(size: size, rating: showsRating ? rating : nil, chip: isHovered ? nil : chip)
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel(album.name)
    .accessibilityValue(
      [chip?.accessibilityValue, rating.map { "Rated \($0)" }].compactMap { $0 }.joined(separator: ", "))
    .accessibilityAction(named: "Play") { play(unfinished) }
    .overlay(alignment: .bottomLeading) {
      if isHovered {
        CoverPlayButton(coverSize: size, help: "\(unfinished == nil ? "Play" : "Resume") \(album.name)") {
          play(unfinished)
        }
          .accessibilityHidden(true)
      }
    }
    .onHover {
      isHovered = $0
      hover($0)
    }
    .contextMenu { AlbumContextMenu(album: album) }
    .albumDragSource(album.id)
  }

  private func open() {
    session.noteOpenedAlbum(album)
    navigation.open(.album(album.id))
  }

  private func play(_ unfinished: AlbumResumeCoordinator.Place?) {
    if let unfinished {
      session.resume(unfinished.item, with: player)
    } else {
      session.perform(.play, albums: [album], in: player)
    }
  }
}

/// An album's cover with its name and a second line, which open it too.
struct AlbumTile: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  let album: RemoteAlbum
  let size: CGFloat
  let detail: String

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      AlbumCoverButton(album: album, size: size)
      VStack(alignment: .leading, spacing: 2) {
        Text(album.name)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(CodaInk.primary)
        Text(detail.nonEmpty ?? " ")
          .font(.system(size: 12))
          .foregroundStyle(CodaInk.secondary)
      }
      .lineLimit(1)
      .frame(width: size, alignment: .leading)
      .contentShape(Rectangle())
      .onTapGesture {
        session.noteOpenedAlbum(album)
        navigation.open(.album(album.id))
      }
      .contextMenu { AlbumContextMenu(album: album) }
      .albumDragSource(album.id)
      // The cover is the album's button.
      .accessibilityHidden(true)
    }
  }
}
