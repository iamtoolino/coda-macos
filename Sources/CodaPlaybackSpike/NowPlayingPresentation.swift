import AppKit
import SwiftUI

enum NowPlayingPresentationMotion {
  static let duration: TimeInterval = 0.34
  /// Until the queue column has surely come to rest.
  static let columnRest = Duration.milliseconds(450)
}

enum NowPlayingAutomaticPresentationTiming {
  static let activeDelay = Duration.seconds(60)
  static let inactiveDelayCap = Duration.seconds(15)

  static func delayAfterBecomingInactive(remaining: Duration?) -> Duration {
    guard let remaining else { return inactiveDelayCap }
    return min(max(.zero, remaining), inactiveDelayCap)
  }
}

@MainActor
final class NowPlayingPresentationController: ObservableObject {
  private static let automaticallyPresentsKey = "automatically-show-now-playing"
  static let userDismissalCountKey = "coda-now-playing-user-dismissals"
  /// The dismiss hint teaches the way out until the user has left Now Playing this often.
  static let dismissHintUserDismissalLimit = 3

  static func dismissHintIsDue(userDismissals: Int) -> Bool {
    userDismissals < dismissHintUserDismissalLimit
  }

  @Published private(set) var isPresented = false
  /// The queue column makes way. It follows `isPresented`, but never turns round on its way: the system ignores that and
  /// leaves the column where it was going.
  @Published private(set) var coversQueueColumn = false
  private var columnMotion: Task<Void, Never>?
  var movesQueueColumn: Bool { columnMotion != nil }
  @Published private(set) var showsDismissHint = false
  @Published var automaticallyPresents: Bool {
    didSet {
      defaults.set(automaticallyPresents, forKey: Self.automaticallyPresentsKey)
      if automaticallyPresents {
        scheduleAutomaticPresentation()
      } else {
        cancelAutomaticPresentation()
      }
    }
  }

  private let defaults: UserDefaults
  /// The window Coda plays in (the Status window and sheets are others).
  private(set) weak var playbackWindow: NSWindow?
  private var isApplicationActive: Bool?
  private var hasEstablishedConnection = false
  private var playbackKey: String?
  private var isPlaying = false
  private var inactivityTask: Task<Void, Never>?
  private var automaticPresentationDeadline: ContinuousClock.Instant?
  private var dismissHintTask: Task<Void, Never>?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    automaticallyPresents = defaults.object(forKey: Self.automaticallyPresentsKey) as? Bool ?? true
  }

  func updateContext(
    window: NSWindow?,
    isApplicationActive: Bool,
    hasEstablishedConnection: Bool,
    playbackKey: String?,
    isPlaying: Bool
  ) {
    let playbackContextChanged =
      playbackWindow !== window
      || self.hasEstablishedConnection != hasEstablishedConnection
      || self.playbackKey != playbackKey
      || self.isPlaying != isPlaying
    let applicationActivityChanged = self.isApplicationActive != isApplicationActive
    // Repeated identical reports are common (every view update); they must not republish.
    guard playbackContextChanged || applicationActivityChanged else { return }

    playbackWindow = window
    self.isApplicationActive = isApplicationActive
    self.hasEstablishedConnection = hasEstablishedConnection
    self.playbackKey = playbackKey
    self.isPlaying = isPlaying

    guard hasEstablishedConnection, playbackKey != nil else {
      dismiss(restartsTimer: false, isUserDismissal: false)
      return
    }

    guard isPlaying else {
      cancelAutomaticPresentation()
      return
    }

    guard !isPresented else { return }
    if applicationActivityChanged {
      if isApplicationActive {
        scheduleAutomaticPresentation(after: NowPlayingAutomaticPresentationTiming.activeDelay)
      } else {
        capAutomaticPresentationForInactiveApplication()
      }
    } else if playbackContextChanged {
      scheduleAutomaticPresentation()
    }
  }

  func noteMeaningfulInteraction() {
    guard !isPresented else { return }
    scheduleAutomaticPresentation()
  }

  func present() {
    present(automatically: false)
  }

  private func present(automatically: Bool) {
    guard !isPresented,
      hasEstablishedConnection,
      playbackKey != nil
    else { return }
    if automatically {
      guard automaticallyPresents, isPlaying else { return }
      // Not under a sheet or alert: the wait starts again (REQ-UI-3).
      guard playbackWindow?.attachedSheet == nil else {
        scheduleAutomaticPresentation()
        return
      }
    }

    cancelAutomaticPresentation()
    playbackWindow?.makeFirstResponder(nil)
    setPresented(true)
    scheduleDismissHint()
  }

  /// One change moves everything (BP-UI-2): the page, Now Playing, the queue column and the toolbar go together.
  private func setPresented(_ presented: Bool) {
    withAnimation(.easeInOut(duration: NowPlayingPresentationMotion.duration)) {
      isPresented = presented
      moveQueueColumn()
    }
  }

  private func moveQueueColumn() {
    guard columnMotion == nil, coversQueueColumn != isPresented else { return }
    coversQueueColumn = isPresented
    columnMotion = Task { [weak self] in
      try? await Task.sleep(for: NowPlayingPresentationMotion.columnRest)
      guard let self else { return }
      columnMotion = nil
      withAnimation(.easeInOut(duration: NowPlayingPresentationMotion.duration)) { self.moveQueueColumn() }
    }
  }

  private func scheduleDismissHint() {
    dismissHintTask?.cancel()
    guard Self.dismissHintIsDue(
      userDismissals: defaults.integer(forKey: Self.userDismissalCountKey)
    ) else { return }
    dismissHintTask = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(
          for: .milliseconds(Int64(NowPlayingPresentationMotion.duration * 1_000) + 400)
        )
        guard let self, self.isPresented else { return }
        withAnimation(.easeOut(duration: 0.35)) { self.showsDismissHint = true }
        try await Task.sleep(for: .seconds(4))
        withAnimation(.easeIn(duration: 0.5)) { self.showsDismissHint = false }
      } catch {}
    }
  }

  private func hideDismissHint() {
    dismissHintTask?.cancel()
    dismissHintTask = nil
    if showsDismissHint { showsDismissHint = false }
  }

  /// After a step in the library (`LibraryNavigation`), taken beneath Now Playing without animation (REQ-UI-3): the new
  /// page is already there as Now Playing fades out. It closes on the next main-queue turn: a pushed page and the close
  /// in one update can leave Now Playing on screen.
  func closeAfterLibraryStep() {
    guard isPresented else { return dismiss() }
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.dismiss() }
    }
  }

  func dismiss(restartsTimer: Bool = true, isUserDismissal: Bool = true) {
    cancelAutomaticPresentation()
    guard isPresented else {
      if restartsTimer { scheduleAutomaticPresentation() }
      return
    }

    hideDismissHint()
    // No star or button keeps the keyboard unseen; the search field does, as it is what closes it.
    if let window = playbackWindow, !(window.firstResponder is NSText) { window.makeFirstResponder(nil) }
    if isUserDismissal {
      defaults.set(
        defaults.integer(forKey: Self.userDismissalCountKey) + 1,
        forKey: Self.userDismissalCountKey
      )
    }
    setPresented(false)
    if restartsTimer { scheduleAutomaticPresentation() }
  }

  private func scheduleAutomaticPresentation(
    after delay: Duration? = nil
  ) {
    guard automaticallyPresents,
      !isPresented,
      hasEstablishedConnection,
      playbackKey != nil,
      isPlaying
    else {
      cancelAutomaticPresentation()
      return
    }

    let delay = delay ?? (
      isApplicationActive == false
        ? NowPlayingAutomaticPresentationTiming.inactiveDelayCap
        : NowPlayingAutomaticPresentationTiming.activeDelay
    )
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: delay)
    let previousDeadline = automaticPresentationDeadline
    automaticPresentationDeadline = deadline
    // Interaction only pushes the deadline later; the running task re-sleeps until it,
    // so frequent scroll and drag events do not recreate the task.
    if inactivityTask != nil, let previousDeadline, previousDeadline <= deadline { return }

    inactivityTask?.cancel()
    inactivityTask = Task { @MainActor [weak self] in
      while true {
        guard let deadline = self?.automaticPresentationDeadline else { return }
        if clock.now < deadline {
          do {
            try await clock.sleep(until: deadline)
          } catch {
            return
          }
          continue
        }
        guard let self else { return }
        self.inactivityTask = nil
        self.automaticPresentationDeadline = nil
        self.present(automatically: true)
        return
      }
    }
  }

  private func capAutomaticPresentationForInactiveApplication() {
    let clock = ContinuousClock()
    let remaining = automaticPresentationDeadline.map { clock.now.duration(to: $0) }
    scheduleAutomaticPresentation(
      after: NowPlayingAutomaticPresentationTiming.delayAfterBecomingInactive(
        remaining: remaining
      )
    )
  }

  private func cancelAutomaticPresentation() {
    inactivityTask?.cancel()
    inactivityTask = nil
    automaticPresentationDeadline = nil
  }

}

/// Tells when the user last did something in the window. A bridge with an event monitor: macOS doesn't report idle time
/// inside a window.
struct NowPlayingActivityObserver: NSViewRepresentable {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @EnvironmentObject private var presentation: NowPlayingPresentationController

  func makeNSView(context: Context) -> NowPlayingActivityView {
    let view = NowPlayingActivityView()
    update(view)
    return view
  }

  func updateNSView(_ nsView: NowPlayingActivityView, context: Context) {
    update(nsView)
  }

  static func dismantleNSView(_ nsView: NowPlayingActivityView, coordinator: ()) {
    nsView.player?.setPlaybackWindowVisible(false)
    nsView.stopObserving()
  }

  private func update(_ view: NowPlayingActivityView) {
    view.presentation = presentation
    view.player = player
    view.hasEstablishedConnection = session.hasEstablishedConnection
    view.playbackKey = player.currentEntry?.nowPlayingPlaybackKey
    view.isPlaying = player.isPlaying
    view.reportContext()
  }
}

@MainActor
final class NowPlayingActivityView: NSView {
  weak var presentation: NowPlayingPresentationController?
  weak var player: PlayerController?
  var hasEstablishedConnection = false
  var playbackKey: String?
  var isPlaying = false

  private weak var observedWindow: NSWindow?
  private var notificationTokens: [NSObjectProtocol] = []
  private var eventMonitor: Any?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard observedWindow !== window else {
      reportContext()
      return
    }
    stopObserving()
    observedWindow = window
    startObserving()
    reportContext()
  }

  /// Called from SwiftUI view updates, so the controller is updated just after the update
  /// instead of publishing during it (which SwiftUI treats as undefined behaviour and can
  /// answer by dropping a later refresh). The main queue keeps reports in order.
  func reportContext() {
    let hasEstablishedConnection = hasEstablishedConnection
    let playbackKey = playbackKey
    let isPlaying = isPlaying
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        let window = self?.observedWindow
        self?.player?.setPlaybackWindowVisible(
          window.map { !$0.isMiniaturized && $0.occlusionState.contains(.visible) } ?? false)
        self?.presentation?.updateContext(
          window: window,
          isApplicationActive: NSApp.isActive,
          hasEstablishedConnection: hasEstablishedConnection,
          playbackKey: playbackKey,
          isPlaying: isPlaying
        )
      }
    }
  }

  func stopObserving() {
    if let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
      self.eventMonitor = nil
    }
    for token in notificationTokens {
      NotificationCenter.default.removeObserver(token)
    }
    notificationTokens.removeAll()
    observedWindow = nil
  }

  private func startObserving() {
    guard let window = observedWindow else { return }
    let center = NotificationCenter.default
    let windowNames: [Notification.Name] = [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.didChangeOcclusionStateNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ]
    notificationTokens = windowNames.map { name in
      center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.reportContext() }
      }
    }
    notificationTokens += [
      NSApplication.didBecomeActiveNotification,
      NSApplication.didResignActiveNotification,
    ].map { name in
      center.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.reportContext() }
      }
    }

    eventMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [
        .leftMouseDown, .rightMouseDown, .otherMouseDown,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .scrollWheel, .keyDown, .swipe, .magnify, .rotate,
      ]
    ) { [weak self, weak window] event in
      guard let self,
        event.window === window || (event.window == nil && window?.isKeyWindow == true)
      else { return event }
      self.presentation?.noteMeaningfulInteraction()
      return event
    }
  }
}

extension QueueEntry {
  var nowPlayingPlaybackKey: String {
    if let albumID, !albumID.isEmpty { return "album:\(albumID)" }
    if let cover { return "cover:\(cover.id)" }
    return "track:\(sourceID)"
  }
}
