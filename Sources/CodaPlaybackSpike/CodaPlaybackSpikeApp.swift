import AppKit
import Darwin
import SwiftUI

@main
struct CodaPlaybackSpikeApp: App {
  @NSApplicationDelegateAdaptor(CodaAppDelegate.self) private var appDelegate
  @StateObject private var session: AppSession
  @StateObject private var player: PlayerController
  @StateObject private var queueHandoff: QueueHandoffCoordinator
  @StateObject private var albumResume: AlbumResumeCoordinator
  @StateObject private var scrobbler: ScrobbleCoordinator
  @StateObject private var playlistSaver: QueuePlaylistSaveCoordinator
  @StateObject private var nowPlayingPresentation: NowPlayingPresentationController
  @State private var navigation: LibraryNavigation
  @State private var theme: ThemeModel
  @State private var queueColumn = QueueColumn()
  @State private var search = LibrarySearch()

  init() {
    let isPlaybackTest = CommandLine.arguments.contains("--mpv-local-transition-test")
    let session = AppSession(loadCredentials: !isPlaybackTest)
    let player = PlayerController()
    let nowPlayingPresentation = NowPlayingPresentationController()
    let navigation = LibraryNavigation()
    navigation.presentation = nowPlayingPresentation
    navigation.follow(session)
    _navigation = State(initialValue: navigation)
    let theme = ThemeModel()
    theme.follow(session: session, navigation: navigation, player: player, presentation: nowPlayingPresentation)
    _theme = State(initialValue: theme)
    _session = StateObject(wrappedValue: session)
    _player = StateObject(wrappedValue: player)
    _nowPlayingPresentation = StateObject(wrappedValue: nowPlayingPresentation)
    _playlistSaver = StateObject(
      wrappedValue: QueuePlaylistSaveCoordinator(session: session)
    )
    let queueHandoff = QueueHandoffCoordinator(session: session, player: player, ownQueues: OwnQueueStore())
    _queueHandoff = StateObject(wrappedValue: queueHandoff)
    _albumResume = StateObject(
      wrappedValue: AlbumResumeCoordinator(session: session, player: player)
    )
    _scrobbler = StateObject(
      wrappedValue: ScrobbleCoordinator(session: session, player: player)
    )
    appDelegate.navigation = navigation
    appDelegate.queueHandoff = queueHandoff
    appDelegate.nowPlayingPresentation = nowPlayingPresentation
  }

  var body: some Scene {
    WindowGroup("Coda") {
      ContentView()
        .environmentObject(session)
        .environmentObject(player)
        .environmentObject(queueHandoff)
        .environmentObject(albumResume)
        .environmentObject(playlistSaver)
        .environmentObject(nowPlayingPresentation)
        .environment(navigation)
        .environment(theme)
        .environment(search)
        .environment(queueColumn)
    }
    .defaultSize(width: 1_280, height: 820)
    .defaultLaunchBehavior(.presented)
    // The window is set up with SwiftUI only (ADR-0006); the rest of its look is on `ContentView`.
    .windowToolbarStyle(.unified)
    .commands {
      CodaStatusCommands()
      CodaRefreshCommands(session: session, playlistSaver: playlistSaver)
      CodaPlaylistCommands(
        session: session,
        player: player,
        playlistSaver: playlistSaver
      )

      QueueEditCommands()
      CodaViewCommands(
        session: session,
        player: player,
        queueColumn: queueColumn,
        nowPlayingPresentation: nowPlayingPresentation,
        playlistSaver: playlistSaver
      )
      CodaLibraryCommands(
        session: session,
        player: player,
        navigation: navigation,
        search: search,
        nowPlayingPresentation: nowPlayingPresentation,
        playlistSaver: playlistSaver
      )
      CodaPlaybackCommands(session: session, player: player, playlistSaver: playlistSaver)
    }

    Window(codaStatusWindowTitle, id: "coda-status") {
      CodaStatusView()
        .preferredColorScheme(.dark)
        .environmentObject(session)
        .environmentObject(player)
    }
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
  }

}

/// The status window's title, also used to exclude it from main-window behavior.
let codaStatusWindowTitle = "Coda Status"

/// The Save sheet or an alert covers the window: its commands wait until it is gone (REQ-PLAT-2).
@MainActor
private func windowIsBlocked(_ session: AppSession, _ playlistSaver: QueuePlaylistSaveCoordinator) -> Bool {
  playlistSaver.isPresented || session.actionFailure != nil
}

// Menu contents live in Commands types that observe only what they show, so the App body
// does not depend on every state object.
private struct CodaViewCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  let queueColumn: QueueColumn
  @ObservedObject var nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator
  @AppStorage(showsAlbumRatingBadgesKey) private var showsAlbumRatingBadges = true

  var body: some Commands {
    let queueIsOff = !session.hasEstablishedConnection || windowIsBlocked(session, playlistSaver)
    CommandGroup(after: .toolbar) {
      Button(queueColumn.isShown && !nowPlayingPresentation.isPresented ? "Hide Queue" : "Show Queue") {
        queueColumn.toggle(closing: nowPlayingPresentation)
      }
        .keyboardShortcut("i", modifiers: [.command, .option])
        .disabled(queueIsOff)
      Button("Go to Current Song") {
        queueColumn.goToCurrentSong(inNowPlaying: nowPlayingPresentation.isPresented)
      }
        .keyboardShortcut("l", modifiers: [.command])
        .disabled(player.currentEntry == nil || queueIsOff)

      Divider()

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
        isOn: $showsAlbumRatingBadges
      )
    }
  }
}

/// What the Library menu asks of the album page on show.
struct AlbumPageActions {
  /// Nil until it is known.
  let album: RemoteAlbum?
  /// The artist's albums around this one; nil at either end.
  let previousAlbum: (@MainActor () -> Void)?
  let nextAlbum: (@MainActor () -> Void)?
  /// Opens the album's artist; nil when it has none.
  let upALevel: (@MainActor () -> Void)?
}

extension FocusedValues {
  @Entry var albumPage: AlbumPageActions?
  /// The current song's album, once known.
  @Entry var nowPlayingAlbum: RemoteAlbum?
}

private struct CodaLibraryCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  let navigation: LibraryNavigation
  let search: LibrarySearch
  @ObservedObject var nowPlayingPresentation: NowPlayingPresentationController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator
  @FocusedValue(\.albumPage) private var albumPage
  @FocusedValue(\.nowPlayingAlbum) private var nowPlayingAlbum

  var body: some Commands {
    let isBlocked = windowIsBlocked(session, playlistSaver)
    let sectionsAreOff = !session.hasEstablishedConnection || isBlocked
    CommandMenu("Library") {
      Button("Back") { navigation.back() }
        .keyboardShortcut("[", modifiers: [.command])
        .disabled(!navigation.canGoBack || isBlocked)

      Button("Forward") { navigation.forward() }
        .keyboardShortcut("]", modifiers: [.command])
        .disabled(!navigation.canGoForward || isBlocked)

      // Finder's Go ▸ Enclosing Folder: from an album to its artist. Not over Now Playing, which hides the album page.
      Button("Up a Level") {
        if let textView = TextFieldKeys.editedText {
          textView.moveToBeginningOfDocument(nil)
        } else {
          albumPage?.upALevel?()
        }
      }
      .keyboardShortcut(.upArrow, modifiers: [.command])
      .disabled(albumPage?.upALevel == nil || nowPlayingPresentation.isPresented || isBlocked)

      // Arrows, because "[" and "]" need ⌥ on a German keyboard.
      Button("Previous Album") { albumPage?.previousAlbum?() }
        .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
        .disabled(albumPage?.previousAlbum == nil || nowPlayingPresentation.isPresented || isBlocked)

      Button("Next Album") { albumPage?.nextAlbum?() }
        .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
        .disabled(albumPage?.nextAlbum == nil || nowPlayingPresentation.isPresented || isBlocked)

      Divider()

      ForEach(Array(LibrarySection.allCases.enumerated()), id: \.element) { index, section in
        Button(section.title) { navigation.select(section) }
          .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
          .disabled(sectionsAreOff)
      }

      Divider()

      // Now Playing's album. Plain digits, so only while Now Playing is shown and the search field hasn't the keyboard.
      Menu("Rating") {
        ForEach((0...5).reversed(), id: \.self) { stars in
          Button(stars == 0 ? "None" : String(repeating: "★", count: stars)) { rateNowPlaying(stars) }
            .keyboardShortcut(KeyEquivalent(Character(String(stars))), modifiers: [])
        }
      }
      .disabled(!nowPlayingPresentation.isPresented || player.currentEntry?.albumID == nil || search.fieldIsFocused || isBlocked)

      let album = nowPlayingPresentation.isPresented ? nowPlayingAlbum : albumPage?.album
      Toggle("Favourite", isOn: session.favourite(album))
        .keyboardShortcut("f", modifiers: [.command, .shift])
        .disabled(album == nil || isBlocked)

      Divider()

      Button("Search") { search.requestFocus() }
        .keyboardShortcut("f", modifiers: [.command])
        .disabled(sectionsAreOff)
    }
  }

  private func rateNowPlaying(_ stars: Int) {
    // Not for digits typed in the Status window, and, as Now Playing's stars, only once the album's rating is known.
    guard NSApp.keyWindow === nowPlayingPresentation.playbackWindow,
      let albumID = player.currentEntry?.albumID, let album = session.cachedAlbumMetadata(id: albumID)
    else { return }
    Task { await session.updateAlbumRating(stars, forAlbumID: albumID, fallback: album.userRating) }
  }
}

/// Playback ▸ Volume Up and Down (REQ-PLAY-8): to the next tenth, also from a level the slider left in between.
enum VolumeStep {
  /// A level this close to a tenth is on it (floating point).
  private static let tolerance = 0.001

  static func up(from volume: Double) -> Double {
    min(1, ((volume * 10 + tolerance).rounded(.down) + 1) / 10)
  }

  static func down(from volume: Double) -> Double {
    max(0, ((volume * 10 - tolerance).rounded(.up) - 1) / 10)
  }
}

/// Space for the name typed in Artists (BP-UI-11): set while its list has the keyboard.
struct TypeSelectSpace {
  /// False when no name is being typed.
  let type: @MainActor () -> Bool
}

extension FocusedValues {
  @Entry var typeSelectSpace: TypeSelectSpace?
}

private struct CodaPlaybackCommands: Commands {
  @ObservedObject var session: AppSession
  @ObservedObject var player: PlayerController
  @ObservedObject var playlistSaver: QueuePlaylistSaveCoordinator
  @FocusedValue(\.typeSelectSpace) private var typeSelectSpace

  var body: some Commands {
    let isBlocked = windowIsBlocked(session, playlistSaver)
    CommandMenu("Playback") {
      let playIsOff = !player.canPlay || isBlocked
      Button(player.isPlaying ? "Pause" : "Play") {
        if !TextFieldKeys.typeSpace(in: TextFieldKeys.editedText), typeSelectSpace?.type() != true {
          player.togglePlayback()
        }
      }
      .keyboardShortcut(shortcut(.space, modifiers: [], isOff: playIsOff))
      .disabled(playIsOff)

      Divider()

      let previousIsOff = !player.canGoPrevious || isBlocked
      Button("Previous Track") {
        if let textView = TextFieldKeys.editedText {
          textView.moveToBeginningOfLine(nil)
        } else {
          player.previous()
        }
      }
        .keyboardShortcut(shortcut(.leftArrow, isOff: previousIsOff))
        .disabled(previousIsOff)
      let nextIsOff = !player.canGoNext || isBlocked
      Button("Next Track") {
        if let textView = TextFieldKeys.editedText {
          textView.moveToEndOfLine(nil)
        } else {
          player.next()
        }
      }
        .keyboardShortcut(shortcut(.rightArrow, isOff: nextIsOff))
        .disabled(nextIsOff)

      Divider()

      // ⌘↑ is Library ▸ Up a Level, so the volume keys take ⌥ as well.
      Button("Volume Up") { player.setVolume(VolumeStep.up(from: player.volume)) }
        .keyboardShortcut(.upArrow, modifiers: [.command, .option])
        .disabled(isBlocked)
      Button("Volume Down") { player.setVolume(VolumeStep.down(from: player.volume)) }
        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
        .disabled(isBlocked)
      Button(player.isEffectivelyMuted ? "Unmute" : "Mute") { player.toggleMute() }
        .keyboardShortcut("m", modifiers: [.command, .option])
        .disabled(isBlocked)

      Divider()

      Toggle("ReplayGain", isOn: Binding(
        get: { player.replayGainEnabled },
        set: { player.setReplayGainEnabled($0) }
      ))
      .help("Match playback loudness using ReplayGain tags, preserving album dynamics for consecutive tracks from the same album.")
      .disabled(isBlocked)

      Divider()

      let clearIsOff = player.queue.isEmpty || isBlocked
      Button("Clear Queue", systemImage: "trash", role: .destructive) {
        clearQueueOrEditText()
      }
      .keyboardShortcut(shortcut(.delete, isOff: clearIsOff))
      .disabled(clearIsOff)
    }
  }

  /// A disabled item still takes its key. These keys also belong to text, lists and alerts, so off, it goes without.
  private func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command, isOff: Bool) -> KeyboardShortcut? {
    isOff ? nil : KeyboardShortcut(key, modifiers: modifiers)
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
  static func typeSpace(in textView: NSTextView?, event: NSEvent? = NSApp?.currentEvent) -> Bool {
    guard let textView else { return false }
    if textView.hasMarkedText(), let event {
      // An input method is composing, and the key is its own.
      textView.interpretKeyEvents([event])
    } else {
      textView.insertText(" ", replacementRange: textView.selectedRange())
    }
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

extension FocusedValues {
  @Entry var codaRefreshAction: CodaRefreshAction?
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
  weak var navigation: LibraryNavigation?
  weak var queueHandoff: QueueHandoffCoordinator?
  weak var nowPlayingPresentation: NowPlayingPresentationController?
  private var terminationSignalSource: DispatchSourceSignal?
  private var mouseNavigationMonitor: Any?

  func applicationWillFinishLaunching(_ notification: Notification) {
    // One window, never tabs: SwiftUI has no setting for macOS's automatic window tabbing.
    NSWindow.allowsAutomaticWindowTabbing = false
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if CommandLine.arguments.contains("--mpv-local-transition-test") {
      Task {
        let success = await PlaybackDiagnostics.runMPVLocalTransitionTest()
        exit(success ? EXIT_SUCCESS : EXIT_FAILURE)
      }
      return
    }

    installMouseNavigationMonitor()
    installGracefulTerminationSignalHandler()
  }

  func applicationWillTerminate(_ notification: Notification) {
    if let mouseNavigationMonitor {
      NSEvent.removeMonitor(mouseNavigationMonitor)
      self.mouseNavigationMonitor = nil
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    queueHandoff?.keepOwnQueueBeforeQuitting()
    if let save = queueHandoff?.prepareTerminationSave() {
      waitForTerminationOperation(timeout: 1) {
        await save.perform()
      }
    }
    return .terminateNow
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

  /// A swipe and the mouse's side buttons are ‹ and › (`HistoryStep`, REQ-PLAT-2). An event monitor because SwiftUI has
  /// no command for a trackpad swipe or an extra mouse button.
  private func installMouseNavigationMonitor() {
    guard mouseNavigationMonitor == nil else { return }
    mouseNavigationMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.swipe, .otherMouseDown]
    ) { [weak self] event in
      guard let self,
        NSApp.isActive,
        let window = event.window, window === NSApp.keyWindow,
        window === self.nowPlayingPresentation?.playbackWindow,
        let step = HistoryStep(event), let navigation = self.navigation
      else { return event }
      switch step {
      case .back: return navigation.back() ? nil : event
      case .forward: return navigation.forward() ? nil : event
      }
    }
  }
}
