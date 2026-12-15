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
  @Environment(QueueColumn.self) private var queueColumn
  /// Measured: a toolbar item can't tell how much room it has.
  @State private var pageWidth: CGFloat = 1_280

  var body: some View {
    ZStack {
      WindowBackdrop()
      PlaybackWindowVisibilityObserver()
        .frame(width: 0, height: 0)
      NowPlayingActivityObserver()
        .frame(width: 0, height: 0)

      PageColumn()
        .frame(minWidth: CodaWindowMetrics.minimumWidth, minHeight: CodaWindowMetrics.minimumHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .toolbar {
          if session.hasEstablishedConnection {
            ToolbarItemGroup(placement: .navigation) {
              HistoryButtons()
            }
            ToolbarItem(placement: .principal) {
              SectionSwitch(
                isCompact: !queueColumn.isShown && pageWidth < CodaWindowMetrics.sectionWordsMinimumWidth)
            }
            ToolbarItem {
              Button(LibrarySection.search.title, systemImage: LibrarySection.search.systemImage) {
                navigation.select(.search)
              }
              .help(LibrarySection.search.title)
            }
          }
        }
        .inspector(isPresented: queueIsPresented) {
          QueueColumnContent()
            .inspectorColumnWidth(
              min: CodaWindowMetrics.queueMinimumWidth,
              ideal: CodaWindowMetrics.queueMinimumWidth,
              max: CodaWindowMetrics.queueMaximumWidth)
        }
    }
    .background {
      // Esc closes Now Playing wherever the keyboard is; a menu item has one shortcut, and Show Now Playing's is ⌘E.
      Button("Close Now Playing") { nowPlayingPresentation.dismiss() }
        .keyboardShortcut(.cancelAction)
        .disabled(!nowPlayingPresentation.isPresented)
        .opacity(0)
        .accessibilityHidden(true)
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
      "Could Not Update Rating",
      isPresented: Binding(
        get: { session.albumRatingErrorMessage != nil },
        set: { if !$0 { session.dismissAlbumRatingError() } }
      )
    ) {
      Button("OK", role: .cancel) { session.dismissAlbumRatingError() }
    } message: {
      Text(session.albumRatingErrorMessage ?? "The server rejected the rating.")
    }
    .onAppear {
      session.startAutomaticConnection()
    }
    .onChange(of: session.activeSessionID) { _, activeSessionID in
      playlistSaver.sessionDidChange(to: activeSessionID)
    }
  }

  /// Only once connected: before that there is no queue.
  private var queueIsPresented: Binding<Bool> {
    Binding(
      get: { session.hasEstablishedConnection && queueColumn.isShown },
      set: { if session.hasEstablishedConnection { queueColumn.isShown = $0 } })
  }
}

/// The page, Now Playing over it, and the playback controls floating at the bottom.
private struct PageColumn: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @Environment(LibraryNavigation.self) private var navigation
  @StateObject private var volumePresentation = PlaybackVolumePresentationState()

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
      .opacity(nowPlayingPresentation.isPresented ? 0 : 1)
      .animation(
        .easeInOut(duration: NowPlayingPresentationMotion.duration),
        value: nowPlayingPresentation.isPresented
      )
      .allowsHitTesting(nowPlayingPresentation.phase.browsingIsInteractive)
      .accessibilityHidden(!nowPlayingPresentation.phase.browsingIsInteractive)

      ZStack(alignment: .bottom) {
        NowPlayingPresentationView()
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

        if session.hasEstablishedConnection {
          if player.canPlay {
            PlaybackVolumePanel()
              .frame(
                width: PlaybackDockMetrics.volumePanelWidth,
                height: PlaybackDockMetrics.volumePanelHeight
              )
              .offset(x: PlaybackDockMetrics.volumePanelHorizontalOffset)
              .padding(.bottom, PlaybackDockMetrics.volumePanelBottomInset)
              .onHover { isInside in
                volumePresentation.updateHover(.panel, isInside: isInside)
              }
              .opacity(volumePresentation.isPresented ? 1 : 0)
              .scaleEffect(
                x: 1,
                y: volumePresentation.isPresented ? 1 : 0.82,
                anchor: .bottom
              )
              .allowsHitTesting(volumePresentation.isPresented)
              .accessibilityHidden(!volumePresentation.isPresented)
              .animation(
                .easeOut(duration: 0.16),
                value: volumePresentation.isPresented
              )
          }

          CompactPlaybackDockHost(volumePresentation: volumePresentation)
            .frame(
              width: PlaybackDockMetrics.collapsedWidth,
              height: 64
            )
        }
      }
      .padding([.horizontal, .bottom], 10)
    }
    .onChange(of: player.currentEntry?.id) {
      volumePresentation.dismiss()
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

private struct CompactPlaybackDockHost: NSViewRepresentable {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(ThemeModel.self) private var theme
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var volumePresentation: PlaybackVolumePresentationState

  func makeNSView(context: Context) -> PassthroughDockHostingView {
    let view = PassthroughDockHostingView(rootView: rootView)
    view.hasPlayableQueue = player.canPlay
    return view
  }

  func updateNSView(_ nsView: PassthroughDockHostingView, context: Context) {
    nsView.hasPlayableQueue = player.canPlay
  }

  private var rootView: CompactPlaybackDockHostingRoot {
    CompactPlaybackDockHostingRoot(
      session: session,
      player: player,
      theme: theme,
      nowPlayingPresentation: nowPlayingPresentation,
      volumePresentation: volumePresentation
    )
  }
}

private struct CompactPlaybackDockHostingRoot: View {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  let theme: ThemeModel
  @ObservedObject var nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var volumePresentation: PlaybackVolumePresentationState

  var body: some View {
    Group {
      // A finished queue keeps the dock: Play starts it again (REQ-PLAY-7).
      if player.canPlay {
        CompactPlaybackDock()
        .environmentObject(session)
        .environmentObject(player)
        .environment(theme)
        .environmentObject(nowPlayingPresentation)
        .environmentObject(volumePresentation)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .transition(
          .opacity.combined(
            with: .scale(scale: 0.97, anchor: .bottom)
          )
        )
      }
    }
    .animation(.easeInOut(duration: 0.2), value: player.canPlay)
  }
}

private final class PassthroughDockHostingView: NSHostingView<CompactPlaybackDockHostingRoot> {
  var hasPlayableQueue = false

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard hasPlayableQueue else { return nil }
    let dockHeight: CGFloat = 52
    let dockY = isFlipped ? 0 : bounds.height - dockHeight
    let dockRect = NSRect(
      x: (bounds.width - dockWidth) / 2,
      y: dockY,
      width: dockWidth,
      height: dockHeight
    )
    guard dockRect.contains(point) else { return nil }
    return super.hitTest(point)
  }

  private var dockWidth: CGFloat {
    PlaybackDockMetrics.collapsedWidth
  }
}

private enum PlaybackDockMetrics {
  static let collapsedWidth: CGFloat = 431
  static let horizontalPadding: CGFloat = 14
  static let controlButtonWidth: CGFloat = 27
  static let progressWidth: CGFloat = 241
  static let volumePanelWidth: CGFloat = 32
  static let volumePanelHeight: CGFloat = 96
  static let volumePanelBottomInset: CGFloat = 64
  static let volumePanelHorizontalOffset =
    collapsedWidth / 2 - horizontalPadding - controlButtonWidth / 2
}

@MainActor
private final class PlaybackVolumePresentationState: ObservableObject {
  enum HoverTarget: Hashable {
    case button
    case panel
  }

  @Published private(set) var isPresented = false
  private var hoveredTargets: Set<HoverTarget> = []
  private var hideTask: Task<Void, Never>?

  func updateHover(_ target: HoverTarget, isInside: Bool) {
    if isInside {
      hoveredTargets.insert(target)
      hideTask?.cancel()
      guard !isPresented else { return }
      isPresented = true
      return
    }

    hoveredTargets.remove(target)
    hideTask?.cancel()
    hideTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(140))
      guard let self, !Task.isCancelled, hoveredTargets.isEmpty else { return }
      isPresented = false
    }
  }

  func dismiss() {
    hideTask?.cancel()
    hideTask = nil
    hoveredTargets.removeAll()
    isPresented = false
  }
}

/// ‹ › (`LibraryNavigation`; ‹ in Now Playing closes it). Also ⌘[ ⌘], a swipe and the mouse's side buttons.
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
        ForEach(LibrarySection.switchable) { section in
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
        nowPlayingPresentation.isPresented || navigation.root == .search ? nil : navigation.root
      },
      set: { section in
        if let section { navigation.select(section) }
      })
  }
}

private struct CompactPlaybackDock: View {
  @EnvironmentObject private var player: PlayerController
  @State private var seekPreviewPosition: Double?

  var body: some View {
    HStack(spacing: 10) {
      PlaybackTransportControls()
      playbackSectionDivider
      PlaybackProgressControl(
        timeline: player.timeline,
        previewPosition: $seekPreviewPosition
      )
      playbackSectionDivider
      PlaybackVolumeControl()
    }
    .font(.caption2.monospacedDigit())
    .foregroundStyle(.secondary)
    .padding(.horizontal, PlaybackDockMetrics.horizontalPadding)
    .frame(
      width: PlaybackDockMetrics.collapsedWidth,
      height: 44
    )
    .floatingPanel(in: Capsule())
    .fixedSize(horizontal: true, vertical: true)
    .contentShape(.interaction, Capsule())
    .onChange(of: player.currentEntry?.id) {
      seekPreviewPosition = nil
    }
  }

  private var playbackSectionDivider: some View {
    Divider()
      .frame(width: 1, height: 24)
      .accessibilityHidden(true)
  }
}

private struct PlaybackProgressControl: View {
  @EnvironmentObject private var player: PlayerController
  @ObservedObject var timeline: PlaybackTimeline
  @Binding var previewPosition: Double?

  var body: some View {
    Group {
      if let errorMessage = player.errorMessage {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
          Text("Playback failed · Press Play to retry")
            .lineLimit(1)
        }
        .help(errorMessage)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback failed")
        .accessibilityHint("Press Play to retry. \(errorMessage)")
      } else {
        HStack(spacing: 10) {
          Text(elapsedLabel)
            .frame(width: 38, alignment: .trailing)
          PlaybackSeekBar(
            position: timeline.snapshot.position,
            duration: displayedDuration,
            isEnabled: player.currentEntry != nil,
            previewPosition: $previewPosition,
            seekAction: player.seek
          )
          .frame(width: 145)
          Text(formatDuration(Int(displayedDuration)))
            .frame(width: 38, alignment: .leading)
        }
      }
    }
    .frame(width: PlaybackDockMetrics.progressWidth)
  }

  private var elapsedLabel: String {
    formatDuration(Int(previewPosition ?? timeline.snapshot.position))
  }

  private var displayedDuration: Double {
    // A finished queue waits at its first song (REQ-PLAY-7).
    if player.currentEntry == nil, let first = player.queue.first {
      return Double(first.durationSeconds)
    }
    return timeline.snapshot.duration
  }
}

private struct PlaybackTransportControls: View {
  @EnvironmentObject private var player: PlayerController

  var body: some View {
    HStack(spacing: 5) {
      PlaybackTransportButton(
        title: "Previous",
        systemImage: "backward.fill",
        isEnabled: player.canGoPrevious
      ) {
        player.previous()
      }
      PlaybackTransportButton(
        title: player.isPlaying ? "Pause" : "Play",
        systemImage: player.isPlaying ? "pause.fill" : "play.fill",
        isEnabled: player.canPlay,
        helpText: playbackHelp
      ) {
        player.togglePlayback()
      }
      PlaybackTransportButton(
        title: "Next",
        systemImage: "forward.fill",
        isEnabled: player.canGoNext
      ) {
        player.next()
      }
    }
  }

  private var playbackHelp: String {
    let action = player.isPlaying ? "Pause" : "Play"
    guard let entry = player.currentEntry else { return action }
    return "\(action) — \(entry.title) · \(entry.artist)"
  }
}

private struct PlaybackTransportButton: View {
  let title: String
  let systemImage: String
  let isEnabled: Bool
  var helpText: String? = nil
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color.primary)
        .frame(width: 27, height: 27)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .focusEffectDisabled()
    .disabled(!isEnabled)
    .opacity(isEnabled ? 1 : 0.35)
    .help(helpText ?? title)
    .accessibilityLabel(title)
  }
}

private struct PlaybackVolumeControl: View {
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var volumePresentation: PlaybackVolumePresentationState

  var body: some View {
    Button {
      player.toggleMute()
    } label: {
      Image(systemName: volumeSystemImage)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Color.primary)
        .frame(width: 27, height: 27)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .focusEffectDisabled()
    .help(player.isEffectivelyMuted ? "Unmute" : "Mute")
    .accessibilityLabel(player.isEffectivelyMuted ? "Unmute" : "Mute")
    .accessibilityValue("\(Int((player.audibleVolume * 100).rounded())) percent")
    .onHover { isInside in
      volumePresentation.updateHover(.button, isInside: isInside)
    }
  }

  private var volumeSystemImage: String {
    if player.isEffectivelyMuted { return "speaker.slash.fill" }
    if player.volume < 0.34 { return "speaker.wave.1.fill" }
    if player.volume < 0.67 { return "speaker.wave.2.fill" }
    return "speaker.wave.3.fill"
  }
}

private struct PlaybackVolumePanel: View {
  @EnvironmentObject private var player: PlayerController
  @Environment(ThemeModel.self) private var theme
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController

  var body: some View {
    VerticalVolumeSlider(
      value: Binding(
        get: { player.audibleVolume },
        set: { player.setVolume($0) }
      ),
      accent: theme.window.fill
    )
    .frame(width: 22, height: 72)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .floatingPanel(in: Capsule())
    .animation(
      .easeInOut(duration: NowPlayingPresentationMotion.duration),
      value: nowPlayingPresentation.isPresented
    )
  }
}

private struct VerticalVolumeSlider: View {
  @Binding var value: Double
  let accent: Color

  var body: some View {
    GeometryReader { geometry in
      let height = max(geometry.size.height, 1)
      let clampedValue = min(max(value, 0), 1)
      let thumbDiameter: CGFloat = 10
      let travel = max(height - thumbDiameter, 1)

      ZStack(alignment: .bottom) {
        Capsule()
          .fill(Color.secondary.opacity(0.28))
          .frame(width: 4, height: travel)

        Capsule()
          .fill(accent)
          .frame(width: 4, height: travel * clampedValue)

        Circle()
          .fill(Color.primary)
          .overlay {
            Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5)
          }
          .shadow(color: .black.opacity(0.30), radius: 2, y: 1)
          .frame(width: thumbDiameter, height: thumbDiameter)
          .offset(y: -travel * clampedValue)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { gesture in
            value = min(max(1 - gesture.location.y / height, 0), 1)
          }
      )
    }
    .help("Volume \(Int((value * 100).rounded())) percent")
    .accessibilityElement()
    .accessibilityLabel("Volume")
    .accessibilityValue("\(Int((value * 100).rounded())) percent")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment:
        value = min(value + 0.05, 1)
      case .decrement:
        value = max(value - 0.05, 0)
      @unknown default:
        break
      }
    }
  }
}

private struct PlaybackSeekBar: View {
  @Environment(ThemeModel.self) private var theme
  @EnvironmentObject private var nowPlayingPresentation: NowPlayingPresentationController
  let position: Double
  let duration: Double
  let isEnabled: Bool
  @Binding var previewPosition: Double?
  let seekAction: (Double) -> Void
  @State private var isHovering = false

  var body: some View {
    GeometryReader { geometry in
      let width = max(geometry.size.width, 1)
      let progress = min(max(displayedPosition / max(duration, 1), 0), 1)

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.secondary.opacity(0.24))
          .frame(height: 3)

        Capsule()
          .fill(theme.window.fill)
          .fadesWithTheme(theme.window)
          .frame(width: width * progress, height: 3)

        if isHovering || previewPosition != nil {
          Circle()
            .fill(theme.window.fill)
            .frame(width: 8, height: 8)
            .position(
              x: min(max(width * progress, 4), width - 4),
              y: geometry.size.height / 2
            )
        }
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard canSeek else { return }
            previewPosition = seekPosition(at: value.location.x, width: width)
          }
          .onEnded { value in
            guard canSeek else { return }
            let target = seekPosition(at: value.location.x, width: width)
            previewPosition = nil
            seekAction(target)
          }
      )
    }
    .frame(height: 18)
    .opacity(canSeek ? 1 : 0.35)
    .onHover { isHovering = $0 }
    .help(
      "\(formatDuration(Int(displayedPosition))) of "
        + formatDuration(Int(duration))
    )
    .accessibilityElement()
    .accessibilityLabel("Playback position")
    .accessibilityValue(
      "\(formatDuration(Int(displayedPosition))) of "
        + formatDuration(Int(duration))
    )
    .accessibilityAdjustableAction { direction in
      guard canSeek else { return }
      let step = max(5, duration / 20)
      switch direction {
      case .increment:
        seekAction(position + step)
      case .decrement:
        seekAction(position - step)
      @unknown default:
        break
      }
    }
    .animation(
      .easeInOut(duration: NowPlayingPresentationMotion.duration),
      value: nowPlayingPresentation.isPresented
    )
  }

  private var canSeek: Bool { isEnabled && duration > 0 }

  private var displayedPosition: Double {
    previewPosition ?? position
  }

  private func seekPosition(at x: CGFloat, width: CGFloat) -> Double {
    let fraction = min(max(x / max(width, 1), 0), 1)
    return duration * fraction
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
        case .search:
          SearchView(resetToken: navigation.rootToken)
        case .artists:
          ArtistsView(kind: .alphabetical, resetToken: navigation.rootToken)
        case .albums:
          AlbumsView(kind: .recentlyAdded, resetToken: navigation.rootToken)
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
      case .artistsCollection(let kind):
        ArtistsView(kind: kind, resetToken: nil)
      case .albumCollection(let kind):
        AlbumsView(kind: kind, resetToken: nil)
      case .artist(let id):
        ArtistDetailView(artistID: id)
      case .album(let id):
        AlbumDetailView(albumID: id)
      case .playlist(let id):
        PlaylistDetailView(playlistID: id)
      }
    }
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

func formatCollectionDuration(_ seconds: Int) -> String {
  guard seconds > 0 else { return "" }
  let hours = seconds / 3_600
  let minutes = (seconds % 3_600) / 60
  if hours > 0 { return "\(hours)h \(minutes)m" }
  return "\(minutes)m"
}

/// "1 album", "3 albums".
func countLabel(_ count: Int, _ singular: String, plural: String? = nil) -> String {
  "\(count) \(count == 1 ? singular : plural ?? singular + "s")"
}
