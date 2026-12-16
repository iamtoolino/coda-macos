import AppKit
import Foundation
import Testing

@testable import CodaPlaybackSpike

/// BP-COL-1: which colours apply where, and when they change.
@MainActor
@Suite("Theme model")
struct ThemeModelTests {
  /// Covers as plain colours. A rendition can be held back until `release`, or fail.
  @MainActor
  final class Covers {
    var colors: [String: NSColor] = ["a": .red, "b": .blue, "p": .green]
    /// Colours of single renditions, over `colors`.
    var renditions: [URL: NSColor] = [:]
    var late: Set<URL> = []
    var failing: Set<URL> = []
    private(set) var loads: [URL] = []
    private var waiting: [URL: [CheckedContinuation<Void, Never>]] = [:]

    func load(_ url: URL) async -> NSImage? {
      loads.append(url)
      if late.contains(url) { await withCheckedContinuation { waiting[url, default: []].append($0) } }
      guard !failing.contains(url), let color = renditions[url] ?? colors[url.lastPathComponent] else { return nil }
      return NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
        color.setFill()
        rect.fill()
        return true
      }
    }

    func release(_ url: URL) {
      late.remove(url)
      waiting.removeValue(forKey: url)?.forEach { $0.resume() }
    }
  }

  private let covers = Covers()

  private func cover(_ id: String) -> CoverReference {
    CoverReference(
      id: id, thumbnailURL: URL(string: "https://music.example.test/192/\(id)")!,
      nowPlayingURL: URL(string: "https://music.example.test/1440/\(id)")!)
  }

  private func song(_ id: String, cover id2: String?) -> QueueEntry {
    QueueEntry(
      sourceID: id, url: URL(string: "https://music.example.test/stream/\(id)")!, cover: id2.map(cover), title: id,
      albumID: id2)
  }

  private func connectedModel() -> ThemeModel {
    let theme = ThemeModel(load: covers.load)
    theme.connectionChanged(isConnected: true)
    return theme
  }

  /// The theme a cover gives by itself.
  private func palette(_ id: String) async -> AccentPalette {
    let colors = Covers()
    colors.colors = covers.colors
    return await CoverThemes(load: colors.load).theme(for: cover(id))!.palette
  }

  private func wait(
    _ condition: () -> Bool, always: () -> Void = {}, sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    for _ in 0..<400 {
      always()
      if condition() { return }
      try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out", sourceLocation: sourceLocation)
  }

  private func settle() async {
    try? await Task.sleep(for: .milliseconds(40))
  }

  @Test("REQ-UI-1: an open album's colours win over the playing album's; under Now Playing the window takes the song's")
  func openAlbumOverPlayingAlbum() async {
    let (red, green) = (await palette("a"), await palette("p"))
    let theme = connectedModel()
    #expect(theme.page == .brand && theme.window == .brand)
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    #expect(theme.page.palette == red)
    #expect(theme.page.cover != nil)

    theme.pathChanged([.album("p")])
    #expect(theme.page.palette == red)
    await theme.showPage(.album("p"), cover: cover("p"))
    #expect(theme.page.palette == green && theme.window == theme.page)
    #expect(theme.nowPlaying.palette == red)

    theme.nowPlayingChanged(isPresented: true)
    #expect(theme.window.palette == red && theme.page.palette == green)
    theme.nowPlayingChanged(isPresented: false)
    #expect(theme.window.palette == green)

    // A page without colours of its own over the album, back, and back to the section.
    theme.pathChanged([.album("p"), .search])
    #expect(theme.page.palette == red)
    theme.pathChanged([.album("p")])
    #expect(theme.page.palette == green)
    theme.pathChanged([])
    #expect(theme.page.palette == red)

    theme.songChanged(current: nil, next: nil)
    #expect(theme.page == .brand && theme.nowPlaying == .brand && theme.nowPlayingArtwork == nil)
  }

  @Test("BP-COL-1: an artist's page takes its colours from the artist's picture, and teal without one")
  func artistPage() async {
    let (red, green, blue) = (await palette("a"), await palette("p"), await palette("b"))
    let theme = connectedModel()
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    // An album and an artist may share an id.
    theme.pathChanged([.album("x"), .artist("x")])
    await theme.showPage(.album("x"), cover: cover("b"))
    await theme.showPage(.artist("x"), cover: cover("p"))
    #expect(theme.page.palette == green && theme.nowPlaying.palette == red)
    theme.pathChanged([.album("x")])
    #expect(theme.page.palette == blue)
    theme.pathChanged([.artist("y")])
    await theme.showPage(.artist("y"), cover: nil)
    #expect(theme.page == .brand)
  }

  @Test("BP-COL-1: one cover gives the window and Now Playing the same colour, from its small rendition")
  func oneColourPerCover() async {
    let red = await palette("a")
    covers.renditions = [cover("a").nowPlayingURL: .blue]
    let theme = connectedModel()
    theme.pathChanged([.album("a")])
    await theme.showPage(.album("a"), cover: cover("a"))
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    #expect(theme.window.palette == red && theme.window == theme.nowPlaying)
    #expect(covers.loads.filter { $0 == cover("a").thumbnailURL }.count == 1)
  }

  @Test("BP-COL-1: between two albums the old colours stay until the new theme is whole, never the brand's")
  func noBrandBetweenAlbums() async {
    let (red, blue) = (await palette("a"), await palette("b"))
    let theme = connectedModel()
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    covers.late = [cover("b").nowPlayingURL]
    theme.songChanged(current: song("2", cover: "b"), next: nil)
    await settle()
    #expect(theme.page.palette == red && theme.nowPlaying.palette == red)
    covers.release(cover("b").nowPlayingURL)
    await wait({ theme.page.palette == blue }, always: {
      #expect(theme.page.palette != .brand)
      #expect(theme.page == theme.nowPlaying)
    })
  }

  @Test("BP-COL-1: a late cover of a song that is gone never shows")
  func lateCoverIsDropped() async {
    let red = await palette("a")
    let theme = connectedModel()
    covers.late = [cover("b").nowPlayingURL]
    theme.songChanged(current: song("2", cover: "b"), next: nil)
    await wait { covers.loads.contains(cover("b").nowPlayingURL) }
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    covers.release(cover("b").nowPlayingURL)
    await settle()
    #expect(theme.playing?.cover?.id == "a" && theme.page.palette == red)
  }

  @Test("BP-COL-1: an album page opened again keeps its newer theme when the older one finishes later")
  func lateAlbumPageIsDropped() async {
    let green = await palette("p")
    let theme = connectedModel()
    theme.pathChanged([.album("p")])
    covers.late = [cover("b").thumbnailURL]
    let early = Task { await theme.showPage(.album("p"), cover: cover("b")) }
    await wait { covers.loads.contains(cover("b").thumbnailURL) }
    theme.pathChanged([])
    theme.pathChanged([.album("p")])
    await theme.showPage(.album("p"), cover: cover("p"))
    covers.release(cover("b").thumbnailURL)
    await early.value
    #expect(theme.page.palette == green)
  }

  @Test("BP-COL-1: a cover that fails is no answer: the brand stands in and the next song asks again")
  func failedCoverIsAskedAgain() async {
    let (red, blue) = (await palette("a"), await palette("b"))
    let theme = connectedModel()
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    covers.failing = [cover("b").thumbnailURL, cover("b").nowPlayingURL]
    theme.songChanged(current: song("2", cover: "b"), next: nil)
    await wait { theme.playing?.cover?.id == "b" }
    #expect(theme.page == .brand && theme.page.palette != red && theme.nowPlayingArtwork == nil)

    covers.failing = []
    theme.songChanged(current: song("3", cover: "b"), next: nil)
    await wait { theme.page.palette == blue }
    #expect(theme.nowPlayingArtwork != nil)

    // Once it has answered, another song of the album loads nothing.
    let loads = covers.loads.count
    theme.songChanged(current: song("4", cover: "b"), next: nil)
    await settle()
    #expect(covers.loads.count == loads)
  }

  @Test("BP-COL-1: a new connection asks again for a cover that failed; without one the window is the brand's")
  func connections() async {
    let red = await palette("a")
    let theme = connectedModel()
    covers.failing = [cover("a").thumbnailURL]
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    #expect(theme.page == .brand)
    covers.failing = []
    theme.connectionChanged(isConnected: false)
    theme.connectionChanged(isConnected: true)
    await wait { theme.page.palette == red }
    theme.connectionChanged(isConnected: false)
    #expect(theme.page == .brand && theme.nowPlaying.palette == red)
  }

  @Test("BP-COL-1: refreshed covers are read again; a refresh that fails keeps what was shown")
  func refreshedCovers() async {
    let (red, blue) = (await palette("a"), await palette("b"))
    let theme = connectedModel()
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.playing != nil }
    let artwork = theme.nowPlayingArtwork
    covers.failing = [cover("a").thumbnailURL, cover("a").nowPlayingURL]
    let loads = covers.loads.count
    theme.coversChanged()
    await wait { covers.loads.count == loads + 2 }
    await settle()
    #expect(theme.page.palette == red && theme.nowPlayingArtwork === artwork)

    covers.failing = []
    covers.colors["a"] = .blue
    theme.coversChanged()
    await wait { theme.page.palette == blue }
  }

  @Test("BP-COL-1: a view that draws during the change still gets the new colours")
  func drawingDuringTheChange() async {
    let red = await palette("a")
    let theme = connectedModel()
    // Draws again as soon as it is told, which is before the new value is stored.
    @MainActor final class Drawing {
      var palette: AccentPalette?
      func draw(_ theme: ThemeModel) {
        palette = withObservationTracking {
          theme.window.palette
        } onChange: {
          MainActor.assumeIsolated { self.draw(theme) }
        }
      }
    }
    let drawing = Drawing()
    drawing.draw(theme)
    theme.songChanged(current: song("1", cover: "a"), next: nil)
    await wait { theme.page.palette == red }
    #expect(drawing.palette == red)
  }

  @Test("BP-COL-1: the next album's cover is loaded ahead")
  func nextAlbumAhead() async {
    let theme = connectedModel()
    theme.songChanged(current: song("1", cover: "a"), next: song("2", cover: "b"))
    await wait { covers.loads.contains(cover("b").thumbnailURL) && covers.loads.contains(cover("b").nowPlayingURL) }
    #expect(theme.playing?.cover?.id != "b")
  }

  @Test("BP-COL-1: the theme follows the app's own models, without a view")
  func followsTheModels() async throws {
    let suiteName = "CodaTests-Theme-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let navigation = LibraryNavigation()
    let presentation = NowPlayingPresentationController(defaults: defaults)
    let session = AppSession(loadCredentials: false)
    let theme = ThemeModel(load: covers.load)
    theme.follow(session: session, navigation: navigation, player: player, presentation: presentation)
    theme.connectionChanged(isConnected: true)
    let (red, blue, green) = (await palette("a"), await palette("b"), await palette("p"))

    player.replaceQueue([song("1", cover: "a"), song("2", cover: "b")], startsPlaying: true)
    await wait { theme.page.palette == red }
    backend.emit(.automaticallyAdvanced)
    await wait { theme.page.palette == blue }
    navigation.open(.album("p"))
    await theme.showPage(.album("p"), cover: cover("p"))
    #expect(theme.page.palette == green)
    navigation.back()
    #expect(theme.page.palette == blue)
    player.clear()
    #expect(theme.page == .brand)
  }
}
