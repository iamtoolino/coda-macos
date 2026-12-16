import AppKit
import SwiftUI

enum CodaWindowMetrics {
  static let minimumWidth: CGFloat = 600
  static let minimumHeight: CGFloat = 600
  static let queueMinimumWidth: CGFloat = 255
  static let queueMaximumWidth: CGFloat = 330
  /// Below this the section switch shows symbols, unless the queue's column takes the toolbar's trailing items.
  static let sectionWordsMinimumWidth: CGFloat = 760
  /// Narrower, the sections make room for Now Playing's volume.
  static let nowPlayingSectionsMinimumWidth: CGFloat = 700
  /// Under everything, where the backdrop doesn't reach: `#090B0D`.
  static let base = Color(red: 9 / 255, green: 11 / 255, blue: 13 / 255)
}

extension View {
  fileprivate func windowMinimum() -> some View {
    frame(minWidth: CodaWindowMetrics.minimumWidth, minHeight: CodaWindowMetrics.minimumHeight)
  }
}

struct ContentView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var playlistSaver: QueuePlaylistSaveCoordinator
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @EnvironmentObject private var queueHandoff: QueueHandoffCoordinator
  @Environment(QueueColumn.self) private var queueColumn
  @Environment(LibrarySearch.self) private var search
  /// Measured: a toolbar item can't tell how much room it has.
  @State private var pageWidth: CGFloat = 1_280
  /// The volume in the capsule, or in Now Playing's toolbar.
  @State private var showsVolume = false
  @State private var speakerIsHovered = false

  var body: some View {
    ZStack {
      WindowBackdrop()
      NowPlayingActivityObserver()
        .frame(width: 0, height: 0)

      Group {
        if session.hasEstablishedConnection {
          library
        } else {
          ConnectionView()
            .windowMinimum()
        }
      }
    }
    .background {
      // Esc closes the volume, then Now Playing, then the search, wherever the keyboard is. A menu item has one
      // shortcut, and Show Now Playing's is ⌘E.
      Button("Close") {
        if showsVolume {
          showsVolume = false
        } else if nowPlayingPresentation.isPresented {
          nowPlayingPresentation.dismiss()
        } else {
          search.end()
        }
      }
      .keyboardShortcut(.cancelAction)
      .disabled(!showsVolume && !nowPlayingPresentation.isPresented && !navigation.isSearching)
      .opacity(0)
      .accessibilityHidden(true)
    }
    .onChange(of: nowPlayingPresentation.isPresented) {
      showsVolume = false
      // The speaker goes without a last word from the pointer.
      speakerIsHovered = false
    }
    .task(id: session.activeSessionID) { await session.checkForLibraryChanges() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      Task { await session.checkForLibraryChanges() }
    }
    .toolbar(removing: .title)
    // The backdrop and the pages run under a toolbar that draws no background of its own. A hard scroll edge (a list's
    // default) would draw an opaque band there.
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    .containerBackground(CodaWindowMetrics.base, for: .window)
    .scrollEdgeEffectStyle(.soft, for: .top)
    .preferredColorScheme(.dark)
    .focusEffectDisabled()
    .sheet(isPresented: $playlistSaver.isPresented) {
      QueuePlaylistSaveSheet()
        .environmentObject(playlistSaver)
    }
    .alert(
      session.actionFailure?.title ?? "",
      isPresented: Binding(
        get: { session.actionFailure != nil },
        set: { if !$0 { session.dismissActionFailure() } }
      ),
      presenting: session.actionFailure
    ) { failure in
      Button("OK", role: .cancel) {}
      Button("Try Again", action: failure.retry)
    } message: { failure in
      Text(failure.message)
    }
    .onAppear {
      session.startAutomaticConnection()
    }
    .onChange(of: session.activeSessionID) { _, activeSessionID in
      playlistSaver.sessionDidChange(to: activeSessionID)
      search.end()
    }
  }

  private var library: some View {
    PageColumn(showsVolume: $showsVolume)
      // Inside the inspector, so the open queue column adds its width to the window's minimum.
      .windowMinimum()
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
      .toolbar { pageToolbar }
      .inspector(isPresented: queueIsPresented) {
        QueueColumnContent(showsVolume: $showsVolume, speakerIsHovered: $speakerIsHovered)
          .inspectorColumnWidth(
            min: CodaWindowMetrics.queueMinimumWidth,
            ideal: CodaWindowMetrics.queueMinimumWidth,
            max: CodaWindowMetrics.queueMaximumWidth)
      }
      .modifier(ToolbarSearch())
  }

  @ToolbarContentBuilder
  private var pageToolbar: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      HistoryButtons()
    }
    ToolbarItem(placement: .principal) {
      SectionSwitch(
        isCompact: !queueIsPresented.wrappedValue && pageWidth < CodaWindowMetrics.sectionWordsMinimumWidth)
    }
    .hidden(nowPlayingPresentation.isPresented && pageWidth < CodaWindowMetrics.nowPlayingSectionsMinimumWidth)
    ToolbarSpacer(.flexible)
    // Hidden, not left out or empty, here and below: an item that comes or goes leaves others in », or the open search
    // field wider than the queue column.
    // Left of the speaker, which is in the queue column's part: that part is too narrow for both once the column is gone.
    ToolbarItem { NowPlayingVolumeSlider(showsVolume: $showsVolume, speakerIsHovered: speakerIsHovered) }
      .hidden(!nowPlayingPresentation.isPresented || !showsVolume)
    ToolbarItem { ContinueFromButton(queue: queueHandoff.continueQueue) }
      .hidden(queueHandoff.continueQueue == nil)
    // Beside the open search field, which fills the queue column's part of the toolbar and would push it into ».
    ToolbarItem { QueueColumnToggle() }
      .hidden(!search.fieldIsOpen)
  }

  /// Now Playing takes the whole window, and the column comes back as it was.
  private var queueIsPresented: Binding<Bool> {
    Binding(
      get: { !nowPlayingPresentation.coversQueueColumn && queueColumn.isShown },
      // Stepping aside for Now Playing is no choice of the user's.
      set: {
        if !nowPlayingPresentation.coversQueueColumn, !nowPlayingPresentation.movesQueueColumn { queueColumn.isShown = $0 }
      })
  }
}

/// The toolbar's search field and its results over the page (BP-UI-12).
private struct ToolbarSearch: ViewModifier {
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(LibrarySearch.self) private var search
  @FocusState private var fieldIsFocused: Bool

  func body(content: Content) -> some View {
    @Bindable var search = search
    content
      .searchable(text: $search.query, placement: .toolbar, prompt: "Search")
      .searchFocused($fieldIsFocused)
      .onSubmit(of: .search) { search.submit() }
      .onChange(of: fieldIsFocused) {
        search.fieldIsFocused = fieldIsFocused
        // A search is a step in the library (REQ-UI-3).
        if fieldIsFocused, nowPlayingPresentation.isPresented { nowPlayingPresentation.closeAfterLibraryStep() }
      }
      .onChange(of: search.focusRequests) { fieldIsFocused = true }
      .onChange(of: search.ends) { fieldIsFocused = false }
      .onChange(of: search.query) {
        if search.text.isEmpty {
          navigation.endSearch()
        } else {
          navigation.showSearch()
        }
      }
      .onChange(of: navigation.path) {
        // Back, or a section, has left the results.
        if !navigation.path.contains(.search), !search.text.isEmpty {
          search.end()
        }
      }
  }
}

/// The page with the playback controls floating at the bottom, and Now Playing over it.
private struct PageColumn: View {
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @Binding var showsVolume: Bool

  var body: some View {
    @Bindable var navigation = navigation
    let showsNowPlaying = nowPlayingPresentation.isPresented
    ZStack {
      NavigationStack(path: $navigation.stackPath) {
        RootContentView()
          .id(navigation.rootToken)
          .navigationDestination(for: LibraryRoute.self) { route in
            RouteContentView(route: route)
          }
      }
      // Also for a page that is smaller, so the capsule stays at the foot.
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // The pages scroll under the capsule and end above it. It goes with them under Now Playing.
      .safeAreaBar(edge: .bottom) {
        PlaybackCapsule(showsVolume: $showsVolume)
          .padding(.bottom, PlaybackCapsuleMetrics.bottomInset)
      }
      .scrollEdgeEffectStyle(.soft, for: .bottom)
      .opacity(showsNowPlaying ? 0 : 1)
      .allowsHitTesting(!showsNowPlaying)
      .accessibilityHidden(showsNowPlaying)
      // Out of the keyboard's reach too.
      .disabled(showsNowPlaying)

      // In the page's column, so it widens with the page as the queue column steps aside.
      NowPlayingView()
        .opacity(showsNowPlaying ? 1 : 0)
        .allowsHitTesting(showsNowPlaying)
        .accessibilityHidden(!showsNowPlaying)
        .disabled(!showsNowPlaying)
    }
  }
}

private struct HistoryButtons: View {
  // Observed for `canGoBack`, which asks whether Now Playing is shown.
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation

  var body: some View {
    Button("Back", systemImage: "chevron.left") { navigation.back() }
      .help(nowPlayingPresentation.isPresented ? "Close Now Playing" : "Back")
      .disabled(!navigation.canGoBack)

    Button("Forward", systemImage: "chevron.right") { navigation.forward() }
      .help("Forward")
      .disabled(!navigation.canGoForward)
  }
}

/// Home · Artists · Albums. The lit section is the one you came from (an album opened from Artists keeps Artists lit);
/// none is lit in Search and Now Playing. Words while there is room, else symbols. Also ⌘1–3 (Library menu).
private struct SectionSwitch: View {
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  let isCompact: Bool

  var body: some View {
    // The toolbar item's view stays and only the control inside it is new when words and symbols swap: the old control
    // keeps its symbols beside the words, and a new one as the item's own view leaves the toolbar with the old layout.
    ZStack {
      Picker("Section", selection: selection) {
        ForEach(LibrarySection.allCases) { section in
          Group {
            if isCompact {
              Image(systemName: section.systemImage)
                .accessibilityLabel(section.title)
            } else {
              Text(section.title)
            }
          }
          .help(section.title)
          .tag(Optional(section))
        }
      }
      .pickerStyle(.segmented)
      .fixedSize()
      .id(isCompact)
    }
  }

  private var selection: Binding<LibrarySection?> {
    Binding(
      get: {
        nowPlayingPresentation.isPresented || navigation.isSearching ? nil : navigation.root
      },
      set: { section in
        if let section { navigation.select(section) }
      })
  }
}

private struct RootContentView: View {
  @Environment(LibraryNavigation.self) private var navigation

  var body: some View {
    Group {
      switch navigation.root {
      case .home:
        HomeView(resetToken: navigation.rootToken)
      case .artists:
        ArtistsView(resetToken: navigation.rootToken)
      case .albums:
        AlbumsView(resetToken: navigation.rootToken)
      }
    }
    .modifier(LibraryPageFrame(page: nil))
  }
}

/// What every page of the stack has: room under the toolbar, its arrival, and the toolbar's ‹ in place of the stack's.
private struct LibraryPageFrame: ViewModifier {
  let page: LibraryRoute?

  func body(content: Content) -> some View {
    // One view for the arrival to move: on the page itself it would end when the content takes the place of "Loading".
    ZStack { content }
      .safeAreaPadding(.top, 16)
      .navigationBarBackButtonHidden()
      .modifier(PageArrival(page: page))
  }
}

private struct RouteContentView: View {
  let route: LibraryRoute

  var body: some View {
    Group {
      switch route {
      case .artist(let id):
        ArtistDetailView(artistID: id)
      case .album(let id):
        AlbumDetailView(albumID: id)
      case .playlist(let id):
        PlaylistDetailView(playlistID: id)
      case .search:
        SearchView()
      case .searchResults(let kind, let query):
        SearchResultsView(kind: kind, query: query)
      }
    }
    // Another page in the same place, as with Next Album, starts with state of its own.
    .id(route)
    .modifier(LibraryPageFrame(page: route))
  }
}

func trackLabel(_ entry: QueueEntry) -> String {
  guard let track = entry.trackNumber else { return "–" }
  return String(track)
}

func formatDuration(_ seconds: Int) -> String {
  let clampedSeconds = max(0, seconds)
  return String(format: "%d:%02d", clampedSeconds / 60, clampedSeconds % 60)
}

/// A length for VoiceOver, in words.
func spokenDuration(_ seconds: Int) -> String {
  Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
}

/// "38m", "1h 11m": rounded to the minute, at least "1m"; empty for no length.
func formatCollectionDuration(_ seconds: Int) -> String {
  guard seconds > 0 else { return "" }
  let minutes = roundedMinutes(seconds)
  return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
}

/// The same length for VoiceOver, in words.
func spokenCollectionDuration(_ seconds: Int) -> String {
  guard seconds > 0 else { return "" }
  return Duration.seconds(roundedMinutes(seconds) * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
}

private func roundedMinutes(_ seconds: Int) -> Int { max(1, (seconds + 30) / 60) }

/// "1 album", "3 albums".
func countLabel(_ count: Int, _ singular: String, plural: String? = nil) -> String {
  "\(count) \(count == 1 ? singular : plural ?? singular + "s")"
}
