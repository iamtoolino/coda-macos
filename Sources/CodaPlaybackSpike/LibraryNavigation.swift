import AppKit
import Combine
import Observation
import SwiftUI

/// The page column's roots, in the toolbar's order; Library ▸ Home, Artists, Albums are ⌘1–3 in the same order.
enum LibrarySection: Int, CaseIterable, Identifiable, Sendable {
  case home
  case artists
  case albums

  var id: Self { self }

  var title: String {
    switch self {
    case .home: "Home"
    case .artists: "Artists"
    case .albums: "Albums"
    }
  }

  var systemImage: String {
    switch self {
    case .home: "house"
    case .artists: "person.2"
    case .albums: "square.stack"
    }
  }
}

/// A page pushed over a root.
enum LibraryRoute: Hashable, Sendable {
  case artist(String)
  case album(String)
  case playlist(String)
  /// The results for the toolbar's search field, over the page the search began on (REQ-LIB-8).
  case search
  /// Search's Show All.
  case searchResults(SearchKind, String)

  var isSearch: Bool {
    switch self {
    case .search, .searchResults: true
    default: false
    }
  }

  /// Album and artist pages take their colours from their own picture (BP-COL-1).
  var hasOwnColours: Bool {
    switch self {
    case .album, .artist: true
    default: false
    }
  }
}

/// The page column's last step, for the page it shows to arrive (BP-UI-2).
struct PageStep: Equatable {
  enum Kind: Equatable {
    case push
    case back
    case forward
    /// Another root, from the right (1, later in the toolbar's order) or the left (−1); 0 for the shown root starting
    /// over, which only fades.
    case section(direction: Int)
    /// The artist's next album (1) or the one before (−1), in this page's place.
    case neighbour(direction: Int)
    /// No arrival: a step beneath Now Playing, which does its own cross-fade.
    case silent
  }

  let kind: Kind
  let id: Int
  let time: ContinuousClock.Instant
  /// The page the step shows: nil for the root.
  let destination: LibraryRoute?
  /// Taken less than `Motion.instantStepInterval` after the step before: no arrival.
  let isInstant: Bool

  /// How the destination arrives; nil when it is simply there. Reduce Motion keeps the fade and drops the travel.
  func arrival(reduceMotion: Bool) -> PageArrivalMotion? {
    guard !isInstant else { return nil }
    let motion: Motion.Arrival
    let direction: CGFloat
    switch kind {
    case .push, .forward: (motion, direction) = (Motion.pageArrival, 1)
    case .back: (motion, direction) = (Motion.pageArrival, -1)
    case .section(let toward) where toward == 0: (motion, direction) = (Motion.sectionFade, 0)
    case .section(let toward), .neighbour(let toward): (motion, direction) = (Motion.pageArrival, toward < 0 ? -1 : 1)
    case .silent: return nil
    }
    return PageArrivalMotion(offset: reduceMotion ? 0 : direction * motion.travel, duration: motion.duration)
  }
}

/// Where an arriving page starts (offset in x, at opacity 0) and how long it takes to settle, ease-out.
struct PageArrivalMotion: Equatable {
  let offset: CGFloat
  let duration: TimeInterval
}

/// Where the page column is, and the way back and forward (REQ-PLAT-2, REQ-UI-3).
///
/// - One root (a section) and the `NavigationStack` path of pages over it.
/// - ‹ (toolbar, ⌘[, mouse button 4, swipe right): Now Playing, which sits over the page like a step forward, closes
///   first; else the top page goes, and › can bring it back.
/// - › (toolbar, ⌘], mouse button 5, swipe left): the page ‹ last left.
/// - Opening a page or showing another root clears ›. A click on the lit section goes back to its root in one step, so
///   the pages it left are › again and a slip on the switch loses nothing.
/// - Every step happens beneath Now Playing and closes it (`NowPlayingPresentationController.closeAfterLibraryStep`).
/// - A new connection, or the end of one, starts over at the root; signing out starts over at Home.
/// - Each step is taken with animations off (the system stack adds none) and noted in `lastStep`, from which the page
///   it shows arrives (`PageArrival`).
@MainActor
@Observable
final class LibraryNavigation {
  private(set) var root: LibrarySection = .home
  /// The pages over the root, top last; the `NavigationStack`'s path.
  private(set) var path: [LibraryRoute] = [] {
    didSet { if path != oldValue { pathChanged?(path) } }
  }
  /// Told of every change, whatever made it (`ThemeModel`).
  @ObservationIgnored var pathChanged: (([LibraryRoute]) -> Void)?
  /// The pages ‹ left, for › (the next one last).
  private(set) var forwardPath: [LibraryRoute] = []
  /// Changes when the root view starts over (another root, a new connection).
  private(set) var rootToken = UUID()
  /// The last step that changed the page shown; nil before the first.
  private(set) var lastStep: PageStep?

  /// Now Playing closes on every step, and ‹ closes it first.
  @ObservationIgnored weak var presentation: NowPlayingPresentationController?
  @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []
  @ObservationIgnored private let clock: () -> ContinuousClock.Instant

  /// `clock`: when a step is taken (tests set it).
  init(clock: @escaping () -> ContinuousClock.Instant = { .now }) {
    self.clock = clock
  }

  /// Starts over whenever the session connects or its connection ends, at Home after signing out.
  func follow(_ session: AppSession) {
    session.$activeSessionID
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] sessionID in self?.startOver(connected: sessionID != nil) }
      .store(in: &subscriptions)
    session.$isSigningOut
      .filter { $0 }
      .sink { [weak self] _ in self?.showHomeRoot() }
      .store(in: &subscriptions)
  }

  private func startOver(connected: Bool) {
    forwardPath.removeAll()
    path.removeAll()
    if connected { rootToken = UUID() }
  }

  /// Home at its root without a step, after signing out.
  func showHomeRoot() {
    forwardPath.removeAll()
    path.removeAll()
    guard root != .home else { return }
    root = .home
    rootToken = UUID()
  }

  // MARK: Steps

  /// The section already shown goes back to its root, as ‹ pressed through all its pages. Another one arrives from its
  /// side of the toolbar's order.
  func select(_ destination: LibrarySection) {
    let kind: PageStep.Kind =
      destination != root
      ? .section(direction: destination.rawValue > root.rawValue ? 1 : -1)
      : path.isEmpty ? .section(direction: 0) : .back
    step(kind) {
      if destination == root {
        leave(path)
        path = []
      } else {
        forwardPath.removeAll()
        root = destination
        path = []
        rootToken = UUID()
      }
    }
  }

  /// Pushes a page, unless it is the one shown; Now Playing closes either way.
  func open(_ route: LibraryRoute) {
    step(.push) {
      guard path.last != route else { return }
      forwardPath.removeAll()
      path.append(route)
    }
  }

  /// The artist's next album (1) or the one before (−1) takes the shown album's place, so ‹ still leads to where the
  /// album was opened from.
  func replaceAlbum(with albumID: String, direction: Int) {
    guard case .album(let shown) = path.last, shown != albumID else { return }
    step(.neighbour(direction: direction)) {
      forwardPath.removeAll()
      path[path.count - 1] = .album(albumID)
    }
  }

  /// The results come over the page shown, or back from what was opened out of them.
  func showSearch() {
    guard path.last != .search else {
      // Other results: › would lead to pages from the ones before.
      forwardPath.removeAll()
      presentation?.closeAfterLibraryStep()
      return
    }
    if let index = path.lastIndex(of: .search) {
      step(.back) {
        forwardPath.removeAll()
        path.removeSubrange((index + 1)...)
      }
    } else {
      open(.search)
    }
  }

  /// The results go, and the page they were over comes back. A page opened out of them stays.
  func endSearch() {
    guard let index = path.lastIndex(of: .search) else { return }
    if isSearching {
      step(.back) { path.removeSubrange(index...) }
    } else {
      path.removeAll(where: \.isSearch)
    }
  }

  /// On the results, or all of one kind.
  var isSearching: Bool { path.last?.isSearch == true }

  var canGoBack: Bool { presentation?.isPresented == true || !path.isEmpty }

  @discardableResult
  func back() -> Bool {
    if let presentation, presentation.isPresented {
      presentation.dismiss()
      return true
    }
    guard let top = path.last else { return false }
    step(.back) {
      leave([top])
      path.removeLast()
    }
    return true
  }

  var canGoForward: Bool { !forwardPath.isEmpty }

  @discardableResult
  func forward() -> Bool {
    guard let next = forwardPath.last else { return false }
    step(.forward) {
      forwardPath.removeLast()
      path.append(next)
    }
    return true
  }

  /// The `NavigationStack`'s binding. The stack only shortens the path by itself (a pop); that counts as ‹.
  var stackPath: [LibraryRoute] {
    get { path }
    set {
      guard newValue != path else { return }
      let isPop = newValue.count < path.count && Array(path.prefix(newValue.count)) == newValue
      if isPop {
        leave(path.suffix(from: newValue.count))
      } else {
        forwardPath.removeAll()
      }
      path = newValue
      noteStep(isPop ? .back : .push)
    }
  }

  // MARK: -

  /// Pages for ›. Not the search results: the field is empty once they are left.
  private func leave(_ pages: some BidirectionalCollection<LibraryRoute>) {
    forwardPath.append(contentsOf: pages.reversed().filter { !$0.isSearch })
  }

  /// Takes a step with animations off, beneath Now Playing when it is shown, and notes it when the page changed.
  private func step(_ kind: PageStep.Kind, _ change: () -> Void) {
    let beneath = presentation?.isPresented == true
    let before = (path, rootToken)
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
    presentation?.closeAfterLibraryStep()
    guard path != before.0 || rootToken != before.1 else { return }
    noteStep(beneath ? .silent : kind)
  }

  private func noteStep(_ kind: PageStep.Kind) {
    let now = clock()
    let isInstant = lastStep.map { $0.time.duration(to: now) < Motion.instantStepInterval } ?? false
    lastStep = PageStep(
      kind: kind, id: (lastStep?.id ?? 0) + 1, time: now, destination: path.last, isInstant: isInstant)
  }
}

/// The page a step shows arrives (BP-UI-2): from `PageStep.arrival`'s offset at opacity 0 to its place,
/// ease-out. On every page of the stack, but only the step's destination moves; the old page has gone at once (the
/// stack swapped it without animation). A newer step drops a running arrival: its own page starts instead, and an
/// instant step on the same page puts it at rest.
///
/// A keyframe animator, so each arrival starts from its own first keyframe and not from whatever was drawn before
/// (an animated state change had nothing to start from on a section switch). A page made by its
/// step starts at rest only if the step doesn't move it, so it never shows for a frame before arriving.
struct PageArrival: ViewModifier {
  /// The page this is on: nil for the root.
  let page: LibraryRoute?
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The step this page last arrived from, and how; the animator's trigger.
  @State private var arrival: Arrival?

  private struct Arrival: Equatable {
    let step: Int
    let motion: PageArrivalMotion?
  }

  /// A page made again long after its step (the stack rebuilding it) doesn't arrive again.
  private static let freshness: Duration = .seconds(1)

  func body(content: Content) -> some View {
    let motion = arrival?.motion
    content
      .keyframeAnimator(initialValue: pendingArrival == nil ? 1.0 : 0.0, trigger: arrival) { content, progress in
        content
          .offset(x: (1 - progress) * (motion?.offset ?? 0))
          .opacity(progress)
      } keyframes: { _ in
        MoveKeyframe(motion == nil ? 1.0 : 0.0)
        LinearKeyframe(1.0, duration: motion?.duration ?? 0.001, timingCurve: .easeOut)
      }
      .onAppear { arrive() }
      .onChange(of: navigation.lastStep?.id) { arrive() }
  }

  /// This page's latest step and how it arrives, while that step is fresh and not yet taken up here.
  private var pendingArrival: PageArrivalMotion? {
    guard let step = navigation.lastStep, step.destination == page, step.id != arrival?.step,
      step.time.duration(to: .now) < Self.freshness
    else { return nil }
    return step.arrival(reduceMotion: reduceMotion)
  }

  private func arrive() {
    guard let step = navigation.lastStep, step.destination == page, step.id != arrival?.step else { return }
    arrival = Arrival(step: step.id, motion: pendingArrival)
  }
}

/// ‹ or › from a trackpad swipe or a mouse's side buttons (buttons 4 and 5, AppKit's `buttonNumber` 3 and 4), as
/// Safari and Finder take them.
enum HistoryStep: Equatable {
  case back
  case forward

  init?(_ event: NSEvent) {
    self.init(type: event.type, buttonNumber: event.type == .otherMouseDown ? event.buttonNumber : 0,
      swipeDeltaX: event.type == .swipe ? event.deltaX : 0)
  }

  init?(type: NSEvent.EventType, buttonNumber: Int, swipeDeltaX: CGFloat) {
    switch type {
    case .otherMouseDown where buttonNumber == 3: self = .back
    case .otherMouseDown where buttonNumber == 4: self = .forward
    case .swipe where swipeDeltaX > 0: self = .back
    case .swipe where swipeDeltaX < 0: self = .forward
    default: return nil
    }
  }
}

/// How pages move (BP-UI-2): targets and durations, nothing continuous.
enum Motion {
  /// A page arriving: it fades in from 0 and moves `travel` pt to its place, ease-out. The old page goes at once.
  struct Arrival: Equatable {
    let travel: CGFloat
    let duration: TimeInterval

    var animation: Animation { .easeOut(duration: duration) }
  }

  /// Push, forward and a section to the right; from −travel on back and a section to the left.
  static let pageArrival = Arrival(travel: 24, duration: 0.22)
  /// The shown root starting over, and a search's first results: a fade only.
  static let sectionFade = Arrival(travel: 0, duration: 0.18)
  /// A step this soon after the one before is instant (key repeat, mashing ‹).
  static let instantStepInterval: Duration = .milliseconds(150)
  /// ▶ and the name of a cover the pointer rests on.
  static let coverRestDelay: Duration = .milliseconds(300)
  static let coverRestIn = Animation.easeOut(duration: 0.2)
  static let coverRestOut = Animation.easeOut(duration: 0.12)
}
