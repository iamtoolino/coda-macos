import AppKit
import Combine
import Observation
import SwiftUI

/// The playing album's theme, shown only once both parts have been asked for.
struct PlayingTheme: Equatable {
  let cover: CoverReference?
  /// nil: the cover couldn't be loaded. The brand colours stand in and it is asked for again.
  let coverTheme: AccentTheme?
  /// Now Playing's cover; nil without one, or when it couldn't be loaded.
  let artwork: NSImage?

  var accent: AccentTheme { coverTheme ?? .brand }
  var isComplete: Bool { coverTheme != nil && (cover == nil || artwork != nil) }
}

/// The one owner of every colour that comes from a cover (ADR-0007, BP-COL-1). It decides which accent applies where
/// and prepares it; views read `page`, `window` or `nowPlaying` and never pick a colour.
///
/// A theme is shown once it is whole, and the one before stays until then, so the window goes from one album's colours
/// straight to the next one's. Views fade by themselves (`fadesWithTheme`).
@Observable @MainActor
final class ThemeModel {
  nonisolated static let crossFadeDuration: TimeInterval = 0.35

  // MARK: Outputs

  /// The library page: the open album's, else the playing album's, else the brand.
  private(set) var page = AccentTheme.brand
  private(set) var playing: PlayingTheme?
  private(set) var nowPlayingIsPresented = false

  /// The backdrop, the queue and the playback controls: the page's, or the playing album's under Now Playing.
  var window: AccentTheme { nowPlayingIsPresented ? playing?.accent ?? page : page }
  var nowPlaying: AccentTheme { playing?.accent ?? .brand }
  /// The previous album's until the new one is ready.
  var nowPlayingArtwork: NSImage? { playing?.artwork }

  // MARK: Inputs, as last reported

  @ObservationIgnored private var isConnected = false
  @ObservationIgnored private var current: QueueEntry?
  /// The albums on the navigation stack, top last; nil for pages without colours of their own.
  @ObservationIgnored private var path: [String?] = []
  @ObservationIgnored private var albumThemes: [String: AccentTheme] = [:]
  /// The latest request per album page: an older one that finishes later is dropped.
  @ObservationIgnored private var albumRequests: [String: UUID] = [:]
  @ObservationIgnored private var preparing: (cover: CoverReference?, task: Task<Void, Never>)?
  @ObservationIgnored private var prefetching: Task<Void, Never>?
  @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

  @ObservationIgnored private let load: CoverThemes.ImageLoader
  @ObservationIgnored private let coverThemes: CoverThemes

  init(load: @escaping CoverThemes.ImageLoader = { await ArtworkImageCache.shared.image(for: $0) }) {
    self.load = load
    coverThemes = CoverThemes(load: load)
  }

  /// Follows the models themselves, not views, so a closed window misses nothing.
  func follow(
    session: AppSession, navigation: LibraryNavigation, player: PlayerController,
    presentation: NowPlayingPresentationController
  ) {
    session.$activeSessionID
      .removeDuplicates()
      .sink { [weak self] in self?.connectionChanged(isConnected: $0 != nil) }
      .store(in: &subscriptions)
    player.$artworkQueueContext
      .sink { [weak self] in self?.songChanged(current: $0.current, next: $0.next) }
      .store(in: &subscriptions)
    presentation.$isPresented
      .removeDuplicates()
      .sink { [weak self] in self?.nowPlayingChanged(isPresented: $0) }
      .store(in: &subscriptions)
    navigation.pathChanged = { [weak self] in self?.pathChanged($0.map(\.displayedAlbumID)) }
    // Refreshed covers: on the next turn, once the cache has let the old ones go.
    ArtworkImageCache.shared.$generation
      .dropFirst()
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.coversChanged() }
      .store(in: &subscriptions)
  }

  // MARK: Inputs

  /// Every new session asks again for the playing cover: the last one may not have answered.
  func connectionChanged(isConnected: Bool) {
    self.isConnected = isConnected
    albumThemes = [:]
    albumRequests = [:]
    if isConnected, let current { prepare(current.cover, again: true) }
    resolve()
  }

  func songChanged(current: QueueEntry?, next: QueueEntry?) {
    self.current = current
    if let current {
      prepare(current.cover)
    } else {
      preparing?.task.cancel()
      preparing = nil
      show(nil)
    }
    prefetching?.cancel()
    prefetching = nil
    if let cover = next?.cover, cover != current?.cover {
      prefetching = Task { [weak self] in _ = await self?.loadTheme(cover) }
    }
    resolve()
  }

  func pathChanged(_ path: [String?]) {
    self.path = path
    let onStack = Set(path.compactMap { $0 })
    albumThemes = albumThemes.filter { onStack.contains($0.key) }
    albumRequests = albumRequests.filter { onStack.contains($0.key) }
    resolve()
  }

  func nowPlayingChanged(isPresented: Bool) {
    guard nowPlayingIsPresented != isPresented else { return }
    set(\.nowPlayingIsPresented, to: isPresented)
  }

  /// An album page knows its cover.
  func showAlbumPage(albumID: String, cover: CoverReference?) async {
    let request = UUID()
    albumRequests[albumID] = request
    let theme = await coverTheme(cover)
    guard albumRequests[albumID] == request, path.contains(albumID) else { return }
    albumThemes[albumID] = theme ?? albumThemes[albumID] ?? .brand
    resolve()
  }

  func coversChanged() {
    coverThemes.removeAll()
    if isConnected, let current { prepare(current.cover, again: true) }
  }

  // MARK: Deciding

  /// A page or song whose theme isn't ready keeps the one on show.
  private func resolve() {
    let next: AccentTheme?
    if !isConnected {
      next = .brand
    } else if let albumID = path.last ?? nil {
      next = albumThemes[albumID]
    } else {
      next = current == nil ? .brand : playing?.accent
    }
    if let next, next != page { set(\.page, to: next) }
  }

  private func show(_ theme: PlayingTheme?) {
    if theme != playing { set(\.playing, to: theme) }
  }

  /// Stores an output and tells views once more. A change inside another one, such as a navigation step, can make
  /// SwiftUI draw during the assignment, before the value is stored; it would then keep the old colours.
  private func set<Value>(_ output: ReferenceWritableKeyPath<ThemeModel, Value>, to value: Value) {
    self[keyPath: output] = value
    withMutation(keyPath: output) {}
  }

  // MARK: Preparing

  /// Nothing to do when the cover is already shown whole, or on its way, unless asked `again`.
  private func prepare(_ cover: CoverReference?, again: Bool = false) {
    if !again {
      if let preparing {
        if preparing.cover == cover { return }
      } else if let playing, playing.cover == cover, playing.isComplete {
        return
      }
    }
    preparing?.task.cancel()
    let task = Task { [weak self] in
      guard let parts = await self?.loadTheme(cover), let self, !Task.isCancelled else { return }
      self.preparing = nil
      // A refresh that fails never takes away what is shown for the same cover.
      let shown = self.playing?.cover == cover ? self.playing : nil
      self.show(
        PlayingTheme(
          cover: cover, coverTheme: parts.theme ?? shown?.coverTheme, artwork: parts.artwork ?? shown?.artwork))
      self.resolve()
    }
    preparing = (cover, task)
  }

  private func loadTheme(_ cover: CoverReference?) async -> (theme: AccentTheme?, artwork: NSImage?) {
    guard let cover else { return (.brand, nil) }
    async let theme = coverThemes.theme(for: cover)
    async let artwork = load(cover.nowPlayingURL)
    return await (theme, artwork)
  }

  private func coverTheme(_ cover: CoverReference?) async -> AccentTheme? {
    guard let cover else { return .brand }
    return await coverThemes.theme(for: cover)
  }
}

extension View {
  /// What is drawn from `theme` changes with the window's one cross-fade.
  func fadesWithTheme(_ theme: some Equatable) -> some View {
    animation(.easeInOut(duration: ThemeModel.crossFadeDuration), value: theme)
  }
}
