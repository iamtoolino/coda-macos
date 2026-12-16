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
  @Binding var showsVolume: Bool
  @Binding var speakerIsHovered: Bool
  @State private var width = CodaWindowMetrics.queueMinimumWidth
  /// Room for the magnifier and the buttons, too little for a field.
  private var roomForButtons: CGFloat { nowPlaying.coversQueueColumn ? 225 : 185 }

  var body: some View {
    QueueList()
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .background {
        QueueColumnSurface()
          .ignoresSafeArea()
      }
      // In the column's part of the toolbar, also while the column is hidden: without room there for a field the system
      // shows the search as a magnifier. The empty item takes that room, as `.searchToolbarBehavior` is for iOS only.
      .toolbar {
        ToolbarItem { Color.clear.frame(minWidth: 0, maxWidth: max(0, width - roomForButtons)).frame(height: 1).accessibilityHidden(true) }
          .sharedBackgroundVisibility(.hidden)
          .hidden(search.fieldIsOpen || !queueColumn.isShown)
        ToolbarSpacer(.flexible)
        // One group with the queue's button, in the same place whether the column is shown or not. It comes and goes with
        // the column: the toolbar, too, loses an item that turns round on its way.
        ToolbarItem { NowPlayingSpeakerButton(showsVolume: $showsVolume, isHovered: $speakerIsHovered) }
          .hidden(search.fieldIsOpen || !nowPlaying.coversQueueColumn)
        ToolbarItem { QueueColumnToggle() }
          .hidden(search.fieldIsOpen)
      }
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
