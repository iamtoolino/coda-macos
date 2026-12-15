import AppKit
import Darwin
import SwiftUI

@main
struct CodaPlaybackSpikeApp: App {
  @NSApplicationDelegateAdaptor(CodaAppDelegate.self) private var appDelegate
  @StateObject private var session: AppSession
  @StateObject private var player: PlayerController
  @StateObject private var queueSelection: QueueSelectionModel
  @StateObject private var queueSelectionShortcuts: QueueSelectionShortcutMonitor
  @StateObject private var artworkTreatments: ArtworkTreatmentSettings
  @StateObject private var playbackArtwork: PlaybackArtworkCoordinator
  @StateObject private var queueHandoff: QueueHandoffCoordinator
  @StateObject private var albumResume: AlbumResumeCoordinator
  @StateObject private var scrobbler: ScrobbleCoordinator
  @StateObject private var playlistSaver: QueuePlaylistSaveCoordinator
  @StateObject private var nowPlayingPresentation: NowPlayingPresentationController

  init() {
    let isPlaybackTest = CommandLine.arguments.contains("--mpv-local-transition-test")
    let session = AppSession(loadCredentials: !isPlaybackTest)
    let player = PlayerController()
    let queueSelection = QueueSelectionModel()
    let artworkTreatments = ArtworkTreatmentSettings()
    let nowPlayingPresentation = NowPlayingPresentationController()
    _session = StateObject(wrappedValue: session)
    _player = StateObject(wrappedValue: player)
    _queueSelection = StateObject(wrappedValue: queueSelection)
    _queueSelectionShortcuts = StateObject(
      wrappedValue: QueueSelectionShortcutMonitor(
        selection: queueSelection,
        player: player,
        session: session,
        nowPlayingPresentation: nowPlayingPresentation
      ))
    _artworkTreatments = StateObject(wrappedValue: artworkTreatments)
    _nowPlayingPresentation = StateObject(wrappedValue: nowPlayingPresentation)
    _playbackArtwork = StateObject(
      wrappedValue: PlaybackArtworkCoordinator(
        session: session,
        player: player,
        treatments: artworkTreatments,
        presentation: nowPlayingPresentation
      )
    )
    _playlistSaver = StateObject(
      wrappedValue: QueuePlaylistSaveCoordinator(session: session)
    )
    let queueHandoff = QueueHandoffCoordinator(session: session, player: player)
    _queueHandoff = StateObject(wrappedValue: queueHandoff)
    _albumResume = StateObject(
      wrappedValue: AlbumResumeCoordinator(session: session, player: player)
    )
    _scrobbler = StateObject(
      wrappedValue: ScrobbleCoordinator(session: session, player: player)
    )
    appDelegate.session = session
    appDelegate.queueHandoff = queueHandoff
    appDelegate.nowPlayingPresentation = nowPlayingPresentation
  }

  var body: some Scene {
    WindowGroup("Coda") {
      ContentView()
        .environmentObject(session)
        .environmentObject(player)
        .environmentObject(queueSelection)
        .environmentObject(artworkTreatments)
        .environmentObject(queueHandoff)
        .environmentObject(albumResume)
        .environmentObject(playlistSaver)
        .environmentObject(nowPlayingPresentation)
    }
    .defaultSize(width: 1_440, height: 900)
    .defaultLaunchBehavior(.presented)
    .commands {
      CodaStatusCommands()
      CodaRefreshCommands(session: session, playlistSaver: playlistSaver)
      CodaPlaylistCommands(
        session: session,
        player: player,
        playlistSaver: playlistSaver
      )

      CodaViewCommands(
        session: session,
        player: player,
        artworkTreatments: artworkTreatments,
        nowPlayingPresentation: nowPlayingPresentation,
        playlistSaver: playlistSaver
      )
      CodaLibraryCommands(
        session: session,
        nowPlayingPresentation: nowPlayingPresentation,
        playlistSaver: playlistSaver
      )
      CodaPlaybackCommands(player: player)
    }

    Window(codaStatusWindowTitle, id: "coda-status") {
      CodaStatusView()
        .environmentObject(session)
        .environmentObject(player)
    }
    .defaultSize(width: 540, height: 700)
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
  }

}

/// The status window's title, also used to exclude it from main-window behavior.
let codaStatusWindowTitle = "Coda Status"

// Menu contents live in Commands types that observe only what they show, so the App body
// does not depend on every state object.
/// The Save sheet or the rating alert covers the window: its commands wait until it is gone (REQ-PLAT-2).
@MainActor
private func windowIsBlocked(_ session: AppSession, _ playlistSaver: QueuePlaylistSaveCoordinator) -> Bool {
  playlistSaver.isPresented || session.albumRatingErrorMessage != nil
}

private struct CodaViewCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  @ObservedObject var artworkTreatments: ArtworkTreatmentSettings
  @ObservedObject var nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator

  var body: some Commands {
    CommandGroup(after: .toolbar) {
      Button(nowPlayingPresentation.isPresented ? "Hide Now Playing" : "Show Now Playing") {
        if nowPlayingPresentation.isPresented {
          nowPlayingPresentation.dismiss()
        } else {
          nowPlayingPresentation.present()
        }
      }
      .keyboardShortcut("e", modifiers: [.command])
      .disabled(
        windowIsBlocked(session, playlistSaver)
          || (!nowPlayingPresentation.isPresented
            && (player.currentEntry == nil || !session.hasEstablishedConnection))
      )

      Toggle(
        "Automatically Show Now Playing",
        isOn: $nowPlayingPresentation.automaticallyPresents
      )

      Divider()

      Toggle(
        "Show Album Rating Badges",
        isOn: $artworkTreatments.showsAlbumRatingLabels
      )
    }
  }
}

private struct CodaLibraryCommands: Commands {
  @ObservedObject var session: AppSession
  let nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator

  var body: some Commands {
    CommandMenu("Library") {
      Button("Back") {
        nowPlayingPresentation.navigateBeneath { session.goBack() }
      }
      .keyboardShortcut("[", modifiers: [.command])
      .disabled(session.path.isEmpty || windowIsBlocked(session, playlistSaver))

      Divider()

      Button("Search") {
        nowPlayingPresentation.navigateBeneath { session.selectRoot(.search) }
      }
      .keyboardShortcut("f", modifiers: [.command])
      .disabled(windowIsBlocked(session, playlistSaver))
    }
  }
}

private struct CodaPlaybackCommands: Commands {
  @ObservedObject var player: PlayerController

  var body: some Commands {
    CommandMenu("Playback") {
      Button(player.isPlaying ? "Pause" : "Play") {
        if !TextFieldKeys.typeSpace(in: TextFieldKeys.editedText) { player.togglePlayback() }
      }
      .keyboardShortcut(.space, modifiers: [])
      .disabled(!player.canPlay)

      Divider()

      Button("Previous Track") {
        if let textView = TextFieldKeys.editedText {
          textView.moveToBeginningOfLine(nil)
        } else {
          player.previous()
        }
      }
        .keyboardShortcut(.leftArrow, modifiers: [.command])
        .disabled(!player.canGoPrevious)
      Button("Next Track") {
        if let textView = TextFieldKeys.editedText {
          textView.moveToEndOfLine(nil)
        } else {
          player.next()
        }
      }
        .keyboardShortcut(.rightArrow, modifiers: [.command])
        .disabled(!player.canGoNext)

      Divider()

      Toggle("ReplayGain", isOn: Binding(
        get: { player.replayGainEnabled },
        set: { player.setReplayGainEnabled($0) }
      ))
      .help("Match playback loudness using ReplayGain tags, preserving album dynamics for consecutive tracks from the same album.")

      Divider()

      Button("Clear Queue", systemImage: "trash", role: .destructive) {
        clearQueueOrEditText()
      }
      .keyboardShortcut(.delete, modifiers: [.command])
    }
  }

  private func clearQueueOrEditText() {
    if let textView = TextFieldKeys.editedText {
      textView.deleteToBeginningOfLine(nil)
    } else if NSApp.keyWindow?.sheetParent == nil {
      player.clearQueue(undoManager: NSApp.keyWindow?.undoManager)
    }
  }
}

/// Menu shortcuts that are also text keys (Space, ⌘←, ⌘→, ⌘⌫) act on the text while one is edited (REQ-PLAT-2).
@MainActor
enum TextFieldKeys {
  /// The text a pressed key edits in the key window, if any: a focused text field edits through an NSTextView.
  /// Nil when the menu item is chosen by click or Return, which means the command itself.
  static var editedText: NSTextView? {
    guard let event = NSApp.currentEvent, event.type == .keyDown,
      event.modifierFlags.contains(.command) || event.characters == " ",
      let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.isEditable
    else { return nil }
    return textView
  }

  /// Types a space into `textView`; false when there is nothing to type into.
  static func typeSpace(in textView: NSTextView?) -> Bool {
    guard let textView else { return false }
    textView.insertText(" ", replacementRange: textView.selectedRange())
    return true
  }
}

private struct CodaPlaylistCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator

  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("Save Queue as Playlist…") {
        playlistSaver.present(queue: player.queue)
      }
      .keyboardShortcut("s", modifiers: [.command])
      .disabled(
        player.queue.isEmpty
          || session.client == nil
          || !session.hasEstablishedConnection
          || windowIsBlocked(session, playlistSaver)
      )
    }
  }
}

struct CodaRefreshAction {
  let perform: @MainActor () -> Void
}

private struct CodaRefreshActionKey: FocusedValueKey {
  typealias Value = CodaRefreshAction
}

extension FocusedValues {
  var codaRefreshAction: CodaRefreshAction? {
    get { self[CodaRefreshActionKey.self] }
    set { self[CodaRefreshActionKey.self] = newValue }
  }
}

private struct CodaRefreshCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator
  @FocusedValue(\.codaRefreshAction) private var refreshAction

  var body: some Commands {
    CommandGroup(after: .toolbar) {
      Button("Refresh") {
        refreshAction?.perform()
      }
      .keyboardShortcut("r", modifiers: [.command])
      .disabled(refreshAction == nil || windowIsBlocked(session, playlistSaver))

      Divider()
    }
  }
}

@MainActor
private final class CodaAppDelegate: NSObject, NSApplicationDelegate {
  weak var session: AppSession?
  weak var queueHandoff: QueueHandoffCoordinator?
  weak var nowPlayingPresentation: NowPlayingPresentationController?
  private var terminationSignalSource: DispatchSourceSignal?
  private var mouseNavigationMonitor: Any?
  private var windowActivationObserver: NSObjectProtocol?

  func applicationWillFinishLaunching(_ notification: Notification) {
    NSWindow.allowsAutomaticWindowTabbing = false
    NSApp.appearance = NSAppearance(named: .darkAqua)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--mpv-local-transition-test") {
      Task {
        let success = await PlaybackDiagnostics.runMPVLocalTransitionTest()
        exit(success ? EXIT_SUCCESS : EXIT_FAILURE)
      }
      return
    }

    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    installMouseNavigationMonitor()
    installWindowActivationObserver()
    installGracefulTerminationSignalHandler()
    DispatchQueue.main.async { self.configureWindows() }
  }

  func applicationWillTerminate(_ notification: Notification) {
    if let mouseNavigationMonitor {
      NSEvent.removeMonitor(mouseNavigationMonitor)
      self.mouseNavigationMonitor = nil
    }
    if let windowActivationObserver {
      NotificationCenter.default.removeObserver(windowActivationObserver)
      self.windowActivationObserver = nil
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if let save = queueHandoff?.prepareTerminationSave() {
      waitForTerminationOperation(timeout: 1) {
        await save.perform()
      }
    }
    return .terminateNow
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    configureWindows()
  }

  func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    DispatchQueue.main.async { self.configureWindows() }
    return true
  }

  private func installGracefulTerminationSignalHandler() {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler {
      NSApp.terminate(nil)
    }
    source.resume()
    terminationSignalSource = source
  }

  private func installMouseNavigationMonitor() {
    guard mouseNavigationMonitor == nil else { return }
    mouseNavigationMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.swipe, .otherMouseDown]
    ) { [weak self] event in
      guard let self,
        NSApp.isActive,
        event.window === NSApp.keyWindow,
        event.window?.title != codaStatusWindowTitle,
        event.window?.sheetParent == nil
      else { return event }

      let isBackEvent =
        (event.type == .swipe && event.deltaX > 0)
        || (event.type == .otherMouseDown && event.buttonNumber == 3)
      guard isBackEvent, let session = self.session, !session.path.isEmpty else { return event }
      self.nowPlayingPresentation?.navigateBeneath { session.goBack() }
      return nil
    }
  }

  private func installWindowActivationObserver() {
    guard windowActivationObserver == nil else { return }
    windowActivationObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard let window = notification.object as? NSWindow else { return }
      DispatchQueue.main.async {
        self?.configure(window)
      }
    }
  }

  private func configureWindows() {
    for window in NSApp.windows {
      configure(window)
    }
  }

  private func configure(_ window: NSWindow) {
    window.tabbingMode = .disallowed
    if window.title == codaStatusWindowTitle {
      window.styleMask.remove(.fullSizeContentView)
      window.titlebarAppearsTransparent = false
      window.titleVisibility = .visible
      window.titlebarSeparatorStyle = .automatic
      window.isOpaque = true
      window.backgroundColor = .windowBackgroundColor
      return
    }
    window.styleMask.insert(.fullSizeContentView)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.titlebarSeparatorStyle = .none
    window.toolbarStyle = .unified
    window.isOpaque = false
    window.backgroundColor = .clear
  }
}
