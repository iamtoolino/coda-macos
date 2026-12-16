import AppKit
import Foundation
import Observation
import SwiftUI

/// The queue column: shown unless the user hides it, and remembered (REQ-QUEUE-3).
@Observable @MainActor
final class QueueColumn {
  static let shownKey = "queue-column-shown"
  @ObservationIgnored private let defaults: UserDefaults

  var isShown: Bool {
    didSet { defaults.set(isShown, forKey: Self.shownKey) }
  }
  /// Go to Current Song: the list brings it to the middle.
  private(set) var currentSongRequest = 0

  /// Now Playing takes the window; showing the column from there goes back to the library.
  func toggle(closing nowPlaying: NowPlayingPresentationController) {
    if nowPlaying.isPresented {
      isShown = true
      nowPlaying.dismiss()
    } else {
      isShown.toggle()
    }
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    isShown = defaults.object(forKey: Self.shownKey) as? Bool ?? true
  }

  /// Now Playing lists the current song itself; the column stays as it was behind it.
  func goToCurrentSong(inNowPlaying: Bool = false) {
    if !inNowPlaying { isShown = true }
    currentSongRequest &+= 1
  }
}

/// The inspector's content: the list on a darker surface up to the window's top.
struct QueueColumnContent: View {
  @EnvironmentObject private var nowPlaying: NowPlayingPresentationController
  @Environment(LibrarySearch.self) private var search
  @Environment(QueueColumn.self) private var queueColumn
  /// The system pushes the column's button into » beside the open search field until the empty item has been away once.
  @Binding var buttonFitsBesideField: Bool
  @State private var width = CodaWindowMetrics.queueMinimumWidth
  /// Until the column has slid out of the way: while its part is wide, the search would open into a field.
  @State private var holdsField = true
  /// Room for the magnifier and the button, too little for a field.
  private static let roomForButtons: CGFloat = 185

  var body: some View {
    QueueList()
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .background {
        QueueColumnSurface()
          .ignoresSafeArea()
      }
      .onChange(of: width) { limitSearchField() }
      .onChange(of: search.fieldIsOpen) { if nowPlaying.coversQueueColumn { letGoOfField() } }
      .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { minX in
        guard nowPlaying.coversQueueColumn, let window = nowPlaying.playbackWindow else { return }
        if window.frame.width - minX < Self.roomForButtons { letGoOfField() }
      }
      .task(id: nowPlaying.coversQueueColumn) {
        if nowPlaying.coversQueueColumn, queueColumn.isShown { try? await Task.sleep(for: NowPlayingPresentationMotion.columnRest) }
        guard !Task.isCancelled else { return }
        if nowPlaying.coversQueueColumn { letGoOfField() } else { holdsField = true }
      }
      // In the column's part of the toolbar, also while the column is hidden: without room there for a field the system
      // shows the search as a magnifier. The empty item takes that room, as `.searchToolbarBehavior` is for iOS only.
      .toolbar {
        // Left out, not hidden: a hidden item keeps its room, a gap beside Now Playing's volume.
        if holdsField {
          ToolbarItem { Color.clear.frame(width: max(0, width - Self.roomForButtons), height: 1).accessibilityHidden(true) }
            .sharedBackgroundVisibility(.hidden)
            .hidden(search.fieldIsOpen || !queueColumn.isShown)
        }
        ToolbarSpacer(.flexible)
        ToolbarItem { QueueColumnToggle() }
          .hidden(search.fieldIsOpen && (!buttonFitsBesideField || nowPlaying.coversQueueColumn))
      }
  }

  private func letGoOfField() {
    // Beside an open field the empty item stays, and the column's button would go into » from then on.
    guard !search.fieldIsOpen else {
      if holdsField { buttonFitsBesideField = false }
      return
    }
    holdsField = false
    // With a wider field the page's button stays in use.
    buttonFitsBesideField = limitSearchField()
  }

  /// The open search field is as wide as the column. SwiftUI has no width for it, the system's own choice is wider once
  /// the empty item has been away, and `preferredWidthForSearchField` doesn't lower its maximum.
  @discardableResult
  private func limitSearchField() -> Bool {
    let items = nowPlaying.playbackWindow?.toolbar?.items ?? []
    guard let view = items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first?.searchField.superview,
      let limit = view.constraints.first(where: {
        $0.firstItem === view && $0.firstAttribute == .width && $0.relation == .lessThanOrEqual && $0.secondItem == nil
      })
    else { return false }
    limit.constant = max(width, CodaWindowMetrics.queueMinimumWidth) - 15
    return true
  }
}

private struct QueueColumnSurface: View {
  @Environment(ThemeModel.self) private var theme

  var body: some View {
    ZStack {
      Color.black.opacity(0.36)
      theme.window.fill.opacity(0.05)
    }
    .fadesWithTheme(theme.window)
    .allowsHitTesting(false)
  }
}

/// Never lit: the column shows the state. Also View ▸ ⌥⌘I.
struct QueueColumnToggle: View {
  @EnvironmentObject private var nowPlaying: NowPlayingPresentationController
  @Environment(QueueColumn.self) private var queueColumn

  var body: some View {
    let title = queueColumn.isShown && !nowPlaying.isPresented ? "Hide Queue" : "Show Queue"
    Button(title, systemImage: "sidebar.trailing") { queueColumn.toggle(closing: nowPlaying) }
      .help("\(title) (⌥⌘I)")
  }
}

/// Another client saved a newer queue (REQ-QUEUE-4).
struct ContinueFromButton: View {
  @State private var isOpen = false
  /// Nil while the toolbar hides the button.
  let queue: RemotePlayQueue?

  var body: some View {
    let title = queue?.continueTitle ?? "Continue"
    Button(title, systemImage: "laptopcomputer.and.iphone") { isOpen = true }
      .badge(Text(" "))
      .help(title)
      .popover(isPresented: $isOpen, arrowEdge: .bottom) {
        if let queue { ContinueFromOffer(queue: queue, isOpen: $isOpen) }
      }
      .onChange(of: queue == nil) { isOpen = false }
  }
}

private struct ContinueFromOffer: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var queueHandoff: QueueHandoffCoordinator
  let queue: RemotePlayQueue
  @Binding var isOpen: Bool

  var body: some View {
    let song = queue.songs[safe: queue.resolvedCurrentIndex]
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: song?.albumArtworkID, purpose: .small))
          .frame(width: 50, height: 50)
        VStack(alignment: .leading, spacing: 2) {
          Text(queue.continueTitle).font(.headline)
          if let song {
            Text([song.title, song.albumName].compactMap(\.nonEmpty).joined(separator: " · "))
              .foregroundStyle(.secondary)
          }
          if let savedAt = queue.savedAt {
            Text(savedAt, format: .relative(presentation: .named))
              .foregroundStyle(.tertiary)
          }
        }
        .font(.callout)
        .lineLimit(1)
      }
      .accessibilityElement(children: .combine)
      HStack {
        Spacer()
        Button("Not Now") {
          isOpen = false
          queueHandoff.declineOffer()
        }
        Button("Continue") {
          isOpen = false
          queueHandoff.continuePlaying()
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(width: 320, alignment: .leading)
  }
}
