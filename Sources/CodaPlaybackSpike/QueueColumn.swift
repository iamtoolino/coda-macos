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

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    isShown = defaults.object(forKey: Self.shownKey) as? Bool ?? true
  }

  func goToCurrentSong() {
    isShown = true
    currentSongRequest &+= 1
  }
}

/// The inspector's content: the list on a darker surface up to the window's top, and the queue's part of the toolbar.
struct QueueColumnContent: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var queueHandoff: QueueHandoffCoordinator

  var body: some View {
    QueueList()
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .background {
        QueueColumnSurface()
          .ignoresSafeArea()
      }
      .toolbar {
        // The items stay while the column is hidden. Before the first connection there is no queue.
        if session.hasEstablishedConnection {
          ToolbarSpacer(.flexible)
          if let queue = queueHandoff.continueQueue {
            ToolbarItem { ContinueFromButton(queue: queue) }
          }
          ToolbarItem { QueueColumnToggle() }
        }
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
private struct QueueColumnToggle: View {
  @Environment(QueueColumn.self) private var queueColumn

  var body: some View {
    let title = queueColumn.isShown ? "Hide Queue" : "Show Queue"
    Button(title, systemImage: "sidebar.trailing") { queueColumn.isShown.toggle() }
      .help("\(title) (⌥⌘I)")
  }
}

/// Another client saved a newer queue (REQ-QUEUE-4). Only here while there is an offer.
private struct ContinueFromButton: View {
  @State private var isOpen = false
  let queue: RemotePlayQueue

  var body: some View {
    Button(queue.continueTitle, systemImage: "laptopcomputer.and.iphone") { isOpen = true }
      .badge(Text(" "))
      .help(queue.continueTitle)
      .popover(isPresented: $isOpen, arrowEdge: .bottom) {
        ContinueFromOffer(queue: queue, isOpen: $isOpen)
      }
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
