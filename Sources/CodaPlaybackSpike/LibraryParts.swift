import AppKit
import SwiftUI

// What Home, Artists, Albums and Search are made of.

/// Between a page's end and the playback capsule.
let pageFootMargin: CGFloat = 16

/// A scrolling page of sections laid out from its width. Measured: how many covers fit, and how large they are, follows from it.
struct LibraryPage<Content: View>: View {
  /// Between its sections, less in a narrow page.
  let spacing: CGFloat
  @ViewBuilder let content: (CGFloat) -> Content
  @State private var scrollerStyle = NSScroller.preferredScrollerStyle

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(alignment: .leading, spacing: min(spacing, Self.isNarrow(geometry.size.width) ? 24 : spacing)) {
          content(contentWidth(geometry.size.width))
        }
          .padding(.horizontal, Self.margin(width: geometry.size.width))
          .padding(.bottom, pageFootMargin)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
      scrollerStyle = NSScroller.preferredScrollerStyle
    }
  }

  private static func isNarrow(_ width: CGFloat) -> Bool { width < 640 }
  private static func margin(width: CGFloat) -> CGFloat { isNarrow(width) ? 24 : 40 }

  /// Without the margins and a scroll bar that takes room, which SwiftUI doesn't report. In steps of 8, so most of a
  /// resize lays nothing out again.
  private func contentWidth(_ width: CGFloat) -> CGFloat {
    let bar = scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    return max((width - 2 * Self.margin(width: width) - bar) / 8, 25).rounded(.down) * 8
  }
}

/// What a page reads for: another value reads again.
struct PageRead: Equatable {
  let resetToken: UUID?
  let reloads: Int
  var kind: AlbumCollectionKind?
}

extension View {
  /// A message where a page's list would be.
  func insteadOfList() -> some View { frame(maxWidth: .infinity, minHeight: 360) }

  /// What ⌘R does on `page`, nil for a root. The pages beneath are alive too, and only the one on show answers.
  func refreshes(page: LibraryRoute?, _ perform: @escaping @MainActor () -> Void) -> some View {
    modifier(PageRefresh(page: page, perform: perform))
  }

  /// Runs `read` once the server has heard of a new play. A run of skipped songs asks once.
  func afterPlays(_ read: @escaping () async -> Void) -> some View { modifier(AfterPlays(read: read)) }
}

private struct PageRefresh: ViewModifier {
  @Environment(LibraryNavigation.self) private var navigation
  let page: LibraryRoute?
  let perform: @MainActor () -> Void

  func body(content: Content) -> some View {
    content.focusedSceneValue(
      \.codaRefreshAction, navigation.path.last == page ? CodaRefreshAction(perform: perform) : nil)
  }
}

private struct AfterPlays: ViewModifier {
  @EnvironmentObject private var player: PlayerController
  let read: () async -> Void
  @State private var plays = 0

  func body(content: Content) -> some View {
    content
      .onChange(of: player.playbackOccurrenceID) { plays += 1 }
      .task(id: plays) {
        guard plays > 0 else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        await read()
        // A play in the meantime waits for its own read.
        guard !Task.isCancelled else { return }
        // The task runs again when its page comes back.
        plays = 0
      }
  }
}

/// A letter, month, year or rating over its run of a grid.
struct BrowserHeading: View {
  @Environment(ThemeModel.self) private var theme
  let title: String
  var spoken: String?

  var body: some View {
    CapsHeading(title)
      .foregroundStyle(theme.page.text)
      .fadesWithTheme(theme.page)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 14)
      .padding(.bottom, 4)
      .accessibilityLabel(spoken ?? title)
      .accessibilityAddTraits(.isHeader)
  }
}

/// Up to three columns of rows.
enum ListColumns {
  static func count(width: CGFloat, gap: CGFloat) -> Int { max(1, min(3, Int((width + gap) / (250 + gap)))) }

  static func columns(_ count: Int, gap: CGFloat) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: gap, alignment: .leading), count: count)
  }
}

/// A section's heading, with "Show All" when there is more.
struct SectionHeader: View {
  let title: String
  let showAll: (() -> Void)?

  var body: some View {
    HStack {
      CountedHeading(title: title)
      Spacer(minLength: 8)
      if let showAll { ShowAllButton(title: title, action: showAll) }
    }
    .frame(height: 24)
  }
}

private struct ShowAllButton: View {
  @Environment(ThemeModel.self) private var theme
  let title: String
  let action: () -> Void

  var body: some View {
    Button("Show All", action: action)
      .buttonStyle(.link)
      .foregroundStyle(theme.page.text)
      .font(.system(size: 12))
      .focusEffectDisabled(false)
      .accessibilityLabel("Show All \(title)")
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
  /// Names the item the pointer rests on.
  var readout: String?
  let count: Int
  let pageSize: Int
  /// How far the content draws past its frame, as a shadow does.
  var bleed: CGFloat = 8
  var showAll: (() -> Void)?
  @ViewBuilder let content: (Range<Int>) -> Content
  @State private var page = 0
  @State private var isForward = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast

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
        if let showAll { ShowAllButton(title: title, action: showAll) }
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

  /// Only the new page moves: the old one would leave as it was last drawn, in the direction of the turn before.
  private var slide: AnyTransition {
    .asymmetric(insertion: .move(edge: isForward ? .trailing : .leading).combined(with: .opacity), removal: .opacity)
  }

  private func turnButton(_ symbol: String, _ label: String, to target: Int, isEnabled: Bool) -> some View {
    let isStrong = contrast == .increased
    return Button {
      isForward = target > page
      withAnimation(.easeOut(duration: 0.26)) { page = target }
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(isEnabled ? (isStrong ? 1 : 0.65) : (isStrong ? 0.4 : 0.2)))
        .frame(width: 26, height: 26)
        .background(.white.opacity(isEnabled ? (isStrong ? 0.2 : 0.07) : 0), in: .circle)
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
              // A new cover when another item takes the place, so the pointer's rest never passes to it.
              cover(item).id(item.id)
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
  @EnvironmentObject private var albumResume: AlbumResumeCoordinator
  @Environment(LibraryNavigation.self) private var navigation
  let album: RemoteAlbum
  let size: CGFloat
  /// A pie where the user left the album, and ▶ goes on from there.
  var resumes = false
  /// For VoiceOver: what the page shows of the cover the pointer rests on (REQ-UI-8).
  var spokenDetail = ""
  /// Told when the pointer comes to rest on the cover and when it leaves.
  var pointerRest: (Bool) -> Void = { _ in }
  @State private var showsPlay = false

  var body: some View {
    let isCurrent = player.currentEntry?.albumID == album.id
    let unfinished = resumes && !isCurrent ? albumResume.item(ofAlbum: album.id) : nil
    let place = resumes ? albumResume.places[album.id] : nil
    let chip: CoverChip? = isCurrent ? .playing(player.isPlaying) : place.map { .unfinished($0.point.progress) }
    let rating = session.rating(for: album)
    Button(action: open) {
      ArtworkImage(url: session.artworkURL(id: album.artworkID, purpose: size > 96 ? .standard : .small), size: size)
        .coverMarks(size: size, rating: rating, chip: showsPlay ? nil : chip)
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel([album.name, album.artistName].compactMap(\.nonEmpty).joined(separator: ", "))
    .accessibilityValue(spokenMarks(rating: rating, chip: chip, detail: spokenDetail))
    .accessibilityAction(named: "Play") { session.play(album, unfinished: unfinished, in: player) }
    .overlay(alignment: .bottomLeading) {
      CoverPlayButton(isShown: showsPlay, coverSize: size, help: "\(unfinished == nil ? "Play" : "Resume") \(album.name)") {
        session.play(album, unfinished: unfinished, in: player)
      }
    }
    .onPointerRest {
      showsPlay = $0
      pointerRest($0)
    }
    .contextMenu { AlbumContextMenu(album: album) }
    .albumDragSource(album.id)
  }

  private func open() {
    session.open(album, in: navigation)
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
      .onTapGesture { session.open(album, in: navigation) }
      .contextMenu { AlbumContextMenu(album: album) }
      .albumDragSource(album.id)
      // The cover is the album's button.
      .accessibilityHidden(true)
    }
  }
}

// MARK: Loading, errors and drags

/// Only once the wait is worth a word.
struct LibraryLoadingView: View {
  let label: String
  @State private var showsIndicator = false

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(label)
        .foregroundStyle(.secondary)
    }
    .opacity(showsIndicator ? 1 : 0)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityHidden(!showsIndicator)
    .task {
      do {
        try await Task.sleep(for: .milliseconds(500))
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      withAnimation(.easeOut(duration: 0.08)) {
        showsIndicator = true
      }
    }
  }
}

struct EmptyLibraryView: View {
  var body: some View {
    ContentUnavailableView(
      "No Albums Yet", systemImage: "square.stack", description: Text("Add music to your server, then press ⌘R."))
  }
}

struct LibraryErrorView: View {
  let title: String
  let message: String
  let retry: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      Button("Try Again", action: retry)
    }
  }
}

extension Collection {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}

extension View {
  func artistDragSource(_ artistID: String) -> some View {
    draggable(QueueDropItem.library(.artist(artistID)))
      .dragConfiguration(.codaInternal())
  }

  func playlistDragSource(_ playlistID: String) -> some View {
    draggable(QueueDropItem.library(.playlist(playlistID)))
      .dragConfiguration(.codaInternal())
  }

  func albumDragSource(_ albumID: String) -> some View {
    draggable(QueueDropItem.library(.album(albumID)))
      .dragConfiguration(.codaInternal())
  }
}
