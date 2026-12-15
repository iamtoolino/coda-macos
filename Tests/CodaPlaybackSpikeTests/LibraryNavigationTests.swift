import AppKit
import Testing

@testable import CodaPlaybackSpike

@MainActor
@Suite("Library navigation")
struct LibraryNavigationTests {
  private let artist = LibraryRoute.artist("artist-1")
  private let album = LibraryRoute.album("album-1")

  /// A clock the test moves by hand.
  private final class TestClock {
    var now = ContinuousClock.now
    func advance(_ duration: Duration) { now = now.advanced(by: duration) }
  }

  @Test("REQ-PLAT-2: Back keeps the page for Forward; a new page or another section clears it")
  func backAndForward() {
    let navigation = LibraryNavigation()
    #expect(!navigation.canGoBack)
    #expect(!navigation.back())
    navigation.open(artist)
    navigation.open(album)
    navigation.back()
    navigation.back()
    #expect(navigation.forwardPath == [album, artist])
    navigation.forward()
    navigation.forward()
    #expect(navigation.path == [artist, album])
    #expect(!navigation.forward())

    navigation.back()
    navigation.open(.playlist("playlist-1"))
    #expect(!navigation.canGoForward)

    navigation.back()
    navigation.select(.albums)
    #expect(navigation.root == .albums)
    #expect(navigation.path.isEmpty)
    #expect(!navigation.canGoForward)
  }

  @Test("REQ-PLAT-2: the lit section goes to its first page and keeps the way forward")
  func litSectionKeepsForward() {
    let navigation = LibraryNavigation()
    let home = navigation.rootToken
    navigation.open(artist)
    navigation.open(album)
    navigation.select(.home)
    #expect(navigation.path.isEmpty)
    #expect(navigation.rootToken == home)
    #expect(navigation.forwardPath == [album, artist])
    navigation.select(.home)
    #expect(navigation.forwardPath == [album, artist])
    navigation.forward()
    #expect(navigation.path == [artist])
    // The page already shown is no step either.
    navigation.open(artist)
    #expect(navigation.forwardPath == [album])
  }

  @Test("REQ-LIB-8: the results come over the page shown, and their end brings it back")
  func searchOverPages() {
    let navigation = LibraryNavigation()
    navigation.select(.albums)
    navigation.open(artist)
    navigation.showSearch()
    navigation.showSearch()
    #expect(navigation.path == [artist, .search])
    #expect(navigation.isSearching)
    navigation.endSearch()
    #expect(navigation.path == [artist])
    #expect(navigation.root == .albums)
    #expect(!navigation.canGoForward)
  }

  @Test("REQ-LIB-8: typing on a page opened from the results goes back to them; clearing the field keeps the page")
  func searchFromResults() {
    let navigation = LibraryNavigation()
    navigation.showSearch()
    navigation.open(artist)
    navigation.open(album)
    navigation.back()
    navigation.showSearch()
    #expect(navigation.path == [.search])
    #expect(!navigation.canGoForward)

    navigation.open(album)
    let step = navigation.lastStep
    navigation.endSearch()
    #expect(navigation.path == [album])
    #expect(navigation.lastStep == step)
  }

  @Test("REQ-PLAT-2: Forward skips the results Back has left")
  func forwardWithoutSearch() {
    let navigation = LibraryNavigation()
    navigation.open(artist)
    navigation.showSearch()
    navigation.open(.searchResults(.albums, "text"))
    navigation.open(album)
    for _ in 0..<3 { navigation.back() }
    #expect(navigation.path == [artist])
    navigation.forward()
    #expect(navigation.path == [artist, album])
    #expect(!navigation.canGoForward)
  }

  @Test("BP-UI-12: other results leave nothing for Forward")
  func typingOnAfterBack() {
    let navigation = LibraryNavigation()
    navigation.showSearch()
    navigation.open(album)
    navigation.back()
    #expect(navigation.canGoForward)
    navigation.showSearch()
    #expect(!navigation.canGoForward)
  }

  @Test("BP-UI-12: ending the search from all results of one kind brings back the page beneath")
  func endingFromShowAll() {
    let navigation = LibraryNavigation()
    navigation.open(artist)
    navigation.showSearch()
    navigation.open(.searchResults(.songs, "text"))
    #expect(navigation.isSearching)
    navigation.endSearch()
    #expect(navigation.path == [artist])

    navigation.showSearch()
    navigation.open(.searchResults(.songs, "text"))
    navigation.open(album)
    navigation.endSearch()
    #expect(navigation.path == [artist, album])
  }

  @Test("BP-UI-6: the artist's next album takes this one's place and arrives from its side")
  func neighbouringAlbum() {
    let clock = TestClock()
    let navigation = LibraryNavigation(clock: { clock.now })
    navigation.open(artist)
    navigation.open(album)
    clock.advance(.seconds(1))
    navigation.replaceAlbum(with: "album-2", direction: -1)
    #expect(navigation.path == [artist, .album("album-2")])
    #expect(navigation.lastStep?.kind == .neighbour(direction: -1))
    #expect(navigation.lastStep?.arrival(reduceMotion: false)?.offset == -24)
    navigation.back()
    #expect(navigation.path == [artist])
    navigation.replaceAlbum(with: "album-3", direction: 1)
    #expect(navigation.path == [artist])
  }

  @Test("REQ-PLAT-2: a pop by the stack itself counts as Back")
  func stackPop() {
    let navigation = LibraryNavigation()
    navigation.open(artist)
    navigation.open(album)
    navigation.stackPath = []
    #expect(navigation.forwardPath == [album, artist])
    #expect(navigation.lastStep?.kind == .back)
  }

  @Test("REQ-SRV-3: Home after signing out is no step")
  func homeRootWithoutStep() {
    let navigation = LibraryNavigation()
    navigation.select(.albums)
    navigation.open(album)
    let step = navigation.lastStep
    navigation.showHomeRoot()
    #expect(navigation.root == .home)
    #expect(navigation.path.isEmpty)
    #expect(!navigation.canGoForward)
    #expect(navigation.lastStep == step)
  }

  @Test("REQ-PLAT-2: the mouse's side buttons and a swipe go back and forward")
  func sideButtonsAndSwipes() {
    #expect(HistoryStep(type: .otherMouseDown, buttonNumber: 3, swipeDeltaX: 0) == .back)
    #expect(HistoryStep(type: .otherMouseDown, buttonNumber: 4, swipeDeltaX: 0) == .forward)
    #expect(HistoryStep(type: .otherMouseDown, buttonNumber: 2, swipeDeltaX: 0) == nil)
    #expect(HistoryStep(type: .swipe, buttonNumber: 0, swipeDeltaX: 1) == .back)
    #expect(HistoryStep(type: .swipe, buttonNumber: 0, swipeDeltaX: -1) == .forward)
    #expect(HistoryStep(type: .swipe, buttonNumber: 0, swipeDeltaX: 0) == nil)
  }

  @Test("BP-UI-2: forward arrives from the right, back from the left, and Reduce Motion only fades")
  func arrivals() {
    func arrival(_ kind: PageStep.Kind, reduceMotion: Bool = false) -> PageArrivalMotion? {
      PageStep(kind: kind, id: 1, time: .now, destination: nil, isInstant: false)
        .arrival(reduceMotion: reduceMotion)
    }
    for kind in [PageStep.Kind.push, .forward, .section(direction: 1)] {
      #expect(arrival(kind) == PageArrivalMotion(offset: 24, duration: 0.22))
      #expect(arrival(kind, reduceMotion: true) == PageArrivalMotion(offset: 0, duration: 0.22))
    }
    for kind in [PageStep.Kind.back, .section(direction: -1)] {
      #expect(arrival(kind) == PageArrivalMotion(offset: -24, duration: 0.22))
      #expect(arrival(kind, reduceMotion: true) == PageArrivalMotion(offset: 0, duration: 0.22))
    }
    #expect(arrival(.section(direction: 0)) == PageArrivalMotion(offset: 0, duration: 0.18))
    #expect(arrival(.silent) == nil)
  }

  @Test("BP-UI-2: sections follow the toolbar's order, and quick steps are instant")
  func sectionsAndInstantSteps() {
    let clock = TestClock()
    let navigation = LibraryNavigation(clock: { clock.now })
    navigation.select(.albums)
    #expect(navigation.lastStep?.kind == .section(direction: 1))
    clock.advance(.milliseconds(149))
    navigation.select(.artists)
    #expect(navigation.lastStep?.kind == .section(direction: -1))
    #expect(navigation.lastStep?.arrival(reduceMotion: false) == nil)
    clock.advance(.milliseconds(150))
    navigation.open(artist)
    #expect(navigation.lastStep?.destination == artist)
    #expect(navigation.lastStep?.arrival(reduceMotion: false) != nil)
  }

  @Test("REQ-PLAY-8: the volume keys go to the next tenth and stop at the ends")
  func volumeSteps() {
    #expect(VolumeStep.up(from: 0.5) == 0.6)
    #expect(VolumeStep.down(from: 0.5) == 0.4)
    #expect(VolumeStep.up(from: 0.56) == 0.6)
    #expect(VolumeStep.down(from: 0.52) == 0.5)
    #expect(VolumeStep.up(from: 0.7) == 0.8)
    #expect(VolumeStep.down(from: 0.3) == 0.2)
    #expect(VolumeStep.up(from: 0.97) == 1)
    #expect(VolumeStep.down(from: 0.04) == 0)
  }
}
