import AppKit
import SwiftUI

enum CodaWindowMetrics {
  static let minimumWidth: CGFloat = 600
  static let minimumHeight: CGFloat = 600
  static let queueMinimumWidth: CGFloat = 255
  static let queueMaximumWidth: CGFloat = 330
  /// Below this the section switch shows symbols, unless the queue's column takes the toolbar's trailing items.
  static let sectionWordsMinimumWidth: CGFloat = 760
  /// Under everything, where the backdrop doesn't reach: `#090B0D`.
  static let base = Color(red: 9 / 255, green: 11 / 255, blue: 13 / 255)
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

  var body: some View {
    ZStack {
      WindowBackdrop()
      PlaybackWindowVisibilityObserver()
        .frame(width: 0, height: 0)
      NowPlayingActivityObserver()
        .frame(width: 0, height: 0)

      PageColumn(showsVolume: $showsVolume)
        .frame(minWidth: CodaWindowMetrics.minimumWidth, minHeight: CodaWindowMetrics.minimumHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .toolbar { pageToolbar }
        .inspector(isPresented: queueIsPresented) {
          QueueColumnContent()
            .inspectorColumnWidth(
              min: CodaWindowMetrics.queueMinimumWidth,
              ideal: CodaWindowMetrics.queueMinimumWidth,
              max: CodaWindowMetrics.queueMaximumWidth)
        }
    }
    .background {
      // Esc closes the volume, then Now Playing, then the search, wherever the keyboard is; a menu item has one shortcut, and Show Now
      // Playing's is ⌘E.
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
    .onChange(of: nowPlayingPresentation.isPresented) { showsVolume = false }
    .modifier(ToolbarSearch())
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
      session.albumUpdateFailure?.title ?? "",
      isPresented: Binding(
        get: { session.albumUpdateFailure != nil },
        set: { if !$0 { session.dismissAlbumUpdateFailure() } }
      ),
      presenting: session.albumUpdateFailure
    ) { _ in
      Button("OK", role: .cancel) { session.dismissAlbumUpdateFailure() }
    } message: { failure in
      Text(failure.message)
    }
    .onAppear {
      session.startAutomaticConnection()
    }
    .onChange(of: session.activeSessionID) { _, activeSessionID in
      playlistSaver.sessionDidChange(to: activeSessionID)
    }
  }

  @ToolbarContentBuilder
  private var pageToolbar: some ToolbarContent {
    if session.hasEstablishedConnection {
      ToolbarItemGroup(placement: .navigation) {
        HistoryButtons()
      }
      ToolbarItem(placement: .principal) {
        SectionSwitch(
          isCompact: !queueIsPresented.wrappedValue && pageWidth < CodaWindowMetrics.sectionWordsMinimumWidth)
      }
      // Not in the column's part of the toolbar: the open search field fills that and would push them into ».
      ToolbarSpacer(.flexible)
      // Hidden, not left out: an item that goes while the search field is open leaves the others in ».
      ToolbarItem { NowPlayingVolume(showsVolume: $showsVolume) }
        .hidden(!nowPlayingPresentation.isPresented)
      if let queue = queueHandoff.continueQueue {
        ToolbarItem { ContinueFromButton(queue: queue) }
      }
      ToolbarItem { QueueColumnToggle() }
    }
  }

  /// Only once connected: before that there is no queue. Now Playing takes the whole window, and the column comes back
  /// as it was.
  private var queueIsPresented: Binding<Bool> {
    let isAway = !session.hasEstablishedConnection || nowPlayingPresentation.isPresented
    return Binding(
      get: { !isAway && queueColumn.isShown },
      set: { if !isAway { queueColumn.isShown = $0 } })
  }
}

/// The toolbar's search field and its results over the page (BP-UI-12).
private struct ToolbarSearch: ViewModifier {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(LibrarySearch.self) private var search
  @FocusState private var fieldIsFocused: Bool

  func body(content: Content) -> some View {
    @Bindable var search = search
    content
      .searchable(text: $search.query, placement: .toolbar, prompt: "Search")
      .searchFocused($fieldIsFocused)
      .onSubmit(of: .search) { search.submit() }
      .onChange(of: fieldIsFocused) { search.fieldIsFocused = fieldIsFocused }
      .onChange(of: search.focusRequests) { fieldIsFocused = true }
      .onChange(of: search.ends) { fieldIsFocused = false }
      .onChange(of: search.query) {
        if !session.hasEstablishedConnection {
          // There is no library to search yet.
          search.query = ""
        } else if search.text.isEmpty {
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

/// The page, Now Playing over it, and the playback controls floating at the bottom.
private struct PageColumn: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @Binding var showsVolume: Bool

  var body: some View {
    @Bindable var navigation = navigation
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
        if session.hasEstablishedConnection {
          PlaybackCapsule(showsVolume: $showsVolume)
            .padding(.bottom, PlaybackCapsuleMetrics.bottomInset)
        }
      }
      .scrollEdgeEffectStyle(.soft, for: .bottom)
      .opacity(nowPlayingPresentation.isPresented ? 0 : 1)
      .animation(
        .easeInOut(duration: NowPlayingPresentationMotion.duration),
        value: nowPlayingPresentation.isPresented
      )
      .allowsHitTesting(nowPlayingPresentation.phase.browsingIsInteractive)
      .accessibilityHidden(!nowPlayingPresentation.phase.browsingIsInteractive)

      ZStack(alignment: .bottom) {
        NowPlayingView()
          .opacity(nowPlayingPresentation.isPresented ? 1 : 0)
          .offset(
            y: nowPlayingPresentation.isPresented
              ? 0 : NowPlayingPresentationMotion.verticalOffset
          )
          .allowsHitTesting(
            nowPlayingPresentation.phase.presentationIsInteractive
          )
          .accessibilityHidden(
            !nowPlayingPresentation.phase.presentationIsInteractive
          )
          .animation(
            .easeInOut(duration: NowPlayingPresentationMotion.duration),
            value: nowPlayingPresentation.isPresented
          )

        Color.clear
          .contentShape(Rectangle())
          .onTapGesture {}
          .allowsHitTesting(nowPlayingPresentation.phase.isTransitioning)
      }
    }
  }
}

private struct PlaybackWindowVisibilityObserver: NSViewRepresentable {
  @EnvironmentObject private var player: PlayerController

  func makeNSView(context: Context) -> PlaybackWindowVisibilityView {
    let view = PlaybackWindowVisibilityView()
    view.onVisibilityChange = player.setPlaybackWindowVisible
    return view
  }

  func updateNSView(_ nsView: PlaybackWindowVisibilityView, context: Context) {
    nsView.onVisibilityChange = player.setPlaybackWindowVisible
    // Report after the view update, never from inside it.
    DispatchQueue.main.async { [weak nsView] in
      MainActor.assumeIsolated { nsView?.reportVisibility() }
    }
  }

  static func dismantleNSView(_ nsView: PlaybackWindowVisibilityView, coordinator: ()) {
    nsView.onVisibilityChange?(false)
    nsView.stopObserving()
  }
}

@MainActor
private final class PlaybackWindowVisibilityView: NSView {
  var onVisibilityChange: ((Bool) -> Void)?

  private weak var observedWindow: NSWindow?
  private var notificationTokens: [NSObjectProtocol] = []

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard observedWindow !== window else {
      reportVisibility()
      return
    }
    stopObserving()
    observedWindow = window
    startObserving()
    reportVisibility()
  }

  func reportVisibility() {
    guard let window = observedWindow else {
      onVisibilityChange?(false)
      return
    }
    onVisibilityChange?(
      !window.isMiniaturized && window.occlusionState.contains(.visible)
    )
  }

  func stopObserving() {
    for token in notificationTokens {
      NotificationCenter.default.removeObserver(token)
    }
    notificationTokens.removeAll()
    observedWindow = nil
  }

  private func startObserving() {
    guard let window = observedWindow else { return }
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      NSWindow.didChangeOcclusionStateNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ]
    notificationTokens = names.map { name in
      center.addObserver(
        forName: name,
        object: window,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.reportVisibility()
        }
      }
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
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation

  var body: some View {
    Group {
      if session.isRestoringConnection {
        NavidromeConnectionView()
      } else if !session.hasEstablishedConnection {
        NavidromeLoginView()
      } else {
        switch navigation.root {
        case .home:
          HomeView(resetToken: navigation.rootToken)
        case .artists:
          ArtistsView(resetToken: navigation.rootToken)
        case .albums:
          AlbumsView(resetToken: navigation.rootToken)
        }
      }
    }
    .modifier(LibraryPageFrame(page: nil))
  }
}

/// What every page of the stack has: room under the toolbar, its arrival, and the toolbar's ‹ in place of the stack's.
private struct LibraryPageFrame: ViewModifier {
  let page: LibraryRoute?

  func body(content: Content) -> some View {
    content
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

private struct NavidromeConnectionView: View {
  @EnvironmentObject private var session: AppSession

  var body: some View {
    VStack(spacing: 14) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .interpolation(.high)
        .frame(width: 72, height: 72)
        .shadow(color: .black.opacity(0.28), radius: 14, y: 7)

      ProgressView()
        .controlSize(.small)

      Text(connectionLabel)
        .font(.callout.weight(.medium))
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .transition(.opacity)
    .accessibilityElement(children: .combine)
  }

  private var connectionLabel: String {
    guard let host = session.configuration?.serverURL.host, !host.isEmpty else {
      return "Connecting to Navidrome…"
    }
    return "Connecting to \(host)…"
  }
}

private struct NavidromeLoginView: View {
  @EnvironmentObject private var session: AppSession
  @State private var serverURL = "https://"
  @State private var username = ""
  @State private var password = ""
  @State private var loadedSavedLogin = false
  @FocusState private var focusedField: LoginField?

  var body: some View {
    VStack(spacing: 22) {
      VStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .interpolation(.high)
          .frame(width: 92, height: 92)
          .shadow(color: .black.opacity(0.3), radius: 16, y: 8)

        Text("Welcome to Coda")
          .font(.system(size: 32, weight: .bold, design: .rounded))
        Text("Connect your Navidrome server to begin.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }

      VStack(spacing: 14) {
        loginField(
          title: "Server",
          systemImage: "network",
          prompt: "https://music.example.com",
          text: edited($serverURL),
          field: .server
        )

        loginField(
          title: "Username",
          systemImage: "person",
          prompt: "Username",
          text: edited($username),
          field: .username
        )

        HStack(spacing: 12) {
          Image(systemName: "lock")
            .frame(width: 18)
            .foregroundStyle(.secondary)
          SecureField("Password", text: edited($password))
            .textFieldStyle(.plain)
            .focused($focusedField, equals: .password)
            .onSubmit(connect)
        }
        .disabled(session.connectionState == .connecting)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))

        if case .failed(let message) = session.connectionState {
          Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
          // Keeps its place when an edit ends the retries, so the field typed in does not move.
          Text("Coda keeps trying and connects once the server answers.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(session.isRetryingConnection ? 1 : 0)
            .accessibilityHidden(!session.isRetryingConnection)
        }

        Button(action: connect) {
          HStack(spacing: 8) {
            if session.connectionState == .connecting {
              ProgressView()
                .controlSize(.small)
            }
            Text(session.connectionState == .connecting ? "Connecting…" : "Connect")
              .fontWeight(.semibold)
          }
          .frame(maxWidth: .infinity)
          .frame(height: 30)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!canConnect || session.connectionState == .connecting)

        #if DEBUG
          Label(
            "Local debug builds keep this login in your private Application Support folder.",
            systemImage: "hammer.fill"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        #else
          Label("Your login is stored in your macOS login Keychain.", systemImage: "key.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
        #endif

        Divider()

        VStack(alignment: .leading, spacing: 3) {
          Text("A larger Navidrome artwork cache can make browsing in Coda smoother.")
            .foregroundStyle(.secondary)
          Link(
            "View setup instructions",
            destination: URL(
              string:
                "https://github.com/iamtoolino/coda-macos/blob/main/docs/artwork-performance.md"
            )!
          )
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(20)
      .frame(width: 430)
      .floatingPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .tint(ArtworkColor.brandAction.color)
    .task {
      guard !loadedSavedLogin else { return }
      loadedSavedLogin = true
      // The login last tried, else the saved one.
      var login = session.configuration.map { StoredLogin(configuration: $0) }
      if login == nil { login = await session.savedLogin() }
      guard let login else {
        focusedField = .server
        return
      }
      serverURL = login.serverURL
      username = login.username
      password = login.password
    }
    .onExitCommand {
      focusedField = nil
    }
  }

  private enum LoginField: Hashable {
    case server
    case username
    case password
  }

  /// A change the user makes in a field ends the retries with the failed login (REQ-SRV-5).
  private func edited(_ text: Binding<String>) -> Binding<String> {
    Binding {
      text.wrappedValue
    } set: { newValue in
      if newValue != text.wrappedValue { session.stopRetryingConnection() }
      text.wrappedValue = newValue
    }
  }

  private var canConnect: Bool {
    !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !password.isEmpty
  }

  private func loginField(
    title: String,
    systemImage: String,
    prompt: String,
    text: Binding<String>,
    field: LoginField
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: systemImage)
        .frame(width: 18)
        .foregroundStyle(.secondary)
      TextField(prompt, text: text)
        .textFieldStyle(.plain)
        .focused($focusedField, equals: field)
        .onSubmit {
          switch field {
          case .server: focusedField = .username
          case .username: focusedField = .password
          case .password: connect()
          }
        }
    }
    .disabled(session.connectionState == .connecting)
    .accessibilityLabel(title)
    .padding(.horizontal, 14)
    .frame(height: 44)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
  }

  private func connect() {
    guard canConnect, session.connectionState != .connecting else { return }
    focusedField = nil
    Task {
      await session.logIn(server: serverURL, username: username, password: password)
    }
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
