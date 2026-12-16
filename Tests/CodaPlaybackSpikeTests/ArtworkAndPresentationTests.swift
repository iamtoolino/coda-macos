import AppKit
import AudioToolbox
import Combine
import Foundation
import SwiftUI
import Testing

@testable import CodaPlaybackSpike

@Suite("Artwork and presentation")
@MainActor
struct ArtworkAndPresentationTests {
  @Test("Now Playing dismiss hint stops after three user dismissals")
  func nowPlayingDismissHintStopsAfterThreeUserDismissals() {
    #expect(NowPlayingPresentationController.dismissHintIsDue(userDismissals: 0))
    #expect(NowPlayingPresentationController.dismissHintIsDue(userDismissals: 2))
    #expect(!NowPlayingPresentationController.dismissHintIsDue(userDismissals: 3))

    let suite = "coda-dismiss-hint-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let controller = NowPlayingPresentationController(defaults: defaults)
    controller.dismiss()
    #expect(defaults.integer(forKey: NowPlayingPresentationController.userDismissalCountKey) == 0)
    #expect(!controller.showsDismissHint)
  }

  @Test("artwork purposes use one size for rows, one for browsing and one for Now Playing")
  func artworkPurposes() {
    #expect(ArtworkPurpose.small.rawValue == 192)
    #expect(ArtworkPurpose.standard.rawValue == 472)
    #expect(ArtworkPurpose.nowPlaying.rawValue == 1_440)
  }

  @Test("artwork invalidation advances the shared cache generation")
  func artworkInvalidationAdvancesTheSharedCacheGeneration() async {
    let cache = ArtworkImageCache.shared
    let previousGeneration = cache.generation
    cache.resetMemory()
    #expect(cache.generation == previousGeneration + 1)
  }

  @Test("BP-COL-1: a cover invalidated while it loads is asked for again, not reported missing")
  func invalidationDuringALoad() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("CodaTests-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: url) }
    let bitmap = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    let cache = ArtworkImageCache()
    let load = Task { await cache.image(for: url) }
    await Task.yield()
    await cache.invalidate(urls: [url])
    #expect(await load.value != nil)
  }

  @Test("REQ-UI-4: a cover that failed once shows when the view comes back to it and it loads")
  func failedCoverComesBack() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CodaTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    /// Covers are told apart by their width.
    func write(_ name: String, width: Int) throws {
      let bitmap = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width, bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
    }
    func artwork(_ name: String) -> ArtworkImage { ArtworkImage(url: folder.appendingPathComponent(name), size: 40) }
    try write("other", width: 8)
    let view = NSHostingView(rootView: artwork("late"))
    // Never ordered in, so nothing shows on the screen.
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    /// Of the picture on show.
    func width() -> Int? {
      window.displayIfNeeded()
      func find(_ layer: CALayer) -> Int? {
        if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
          return (contents as! CGImage).width
        }
        return layer.sublayers?.lazy.compactMap(find).first
      }
      return view.layer.flatMap(find)
    }
    _ = width()
    // Long enough to ask for the cover and be refused.
    try await Task.sleep(for: .milliseconds(300))
    view.rootView = artwork("other")
    await waitUntil { width() == 8 }
    try #require(width() == 8)
    try write("late", width: 4)
    view.rootView = artwork("late")
    await waitUntil { width() == 4 }
    #expect(width() == 4)
  }

  @Test("artwork uses an ephemeral session with bounded memory-only caches")
  func artworkUsesAnEphemeralSessionWithBoundedMemoryOnlyCaches() {
    let cache = CodaURLSessions.artworkCache
    let configuration = CodaURLSessions.artwork.configuration

    #expect(cache !== URLCache.shared)
    #expect(cache.memoryCapacity == ArtworkURLCachePolicy.memoryCapacity)
    #expect(cache.diskCapacity == ArtworkURLCachePolicy.diskCapacity)
    #expect(cache.memoryCapacity == 256 * 1_024 * 1_024)
    #expect(cache.diskCapacity == 0)
    #expect(ArtworkImageCache.decodedImageCapacity == 128 * 1_024 * 1_024)
    #expect(configuration.urlCache === cache)
    #expect(configuration.httpShouldSetCookies == false)
    #expect(configuration.httpCookieStorage == nil)
    #expect(configuration.urlCredentialStorage == nil)
  }

  @Test("artwork response cache uses the server cache policy")
  func artworkResponseCacheUsesTheServerCachePolicy() throws {
    let url = try #require(URL(string: "https://music.example.test/cover?size=472"))
    let request = ArtworkURLCachePolicy.request(for: url)

    #expect(ArtworkURLCachePolicy.requestCachePolicy == .useProtocolCachePolicy)
    #expect(request.cachePolicy == .useProtocolCachePolicy)
    #expect(CodaURLSessions.artwork.configuration.requestCachePolicy == .useProtocolCachePolicy)
  }

  @Test("API requests remain ephemeral and uncached")
  func apiRequestsRemainEphemeralAndUncached() {
    #expect(CodaURLSessions.api.configuration.urlCache == nil)
    #expect(CodaURLSessions.api.configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
  }

  @Test("targeted artwork refresh preserves unrelated cached responses")
  func targetedArtworkRefreshPreservesUnrelatedCachedResponses() async throws {
    let responseCache = URLCache(memoryCapacity: 1 * 1_024 * 1_024, diskCapacity: 0)
    let cache = ArtworkImageCache(
      responseCache: responseCache,
      session: ArtworkURLCachePolicy.makeSession(cache: responseCache)
    )
    let refreshedURL = try #require(URL(string: "https://music.example.test/refreshed?size=472"))
    let retainedURL = try #require(URL(string: "https://music.example.test/retained?size=472"))
    let refreshedRequest = ArtworkURLCachePolicy.request(for: refreshedURL)
    let retainedRequest = ArtworkURLCachePolicy.request(for: retainedURL)
    let response = try #require(
      HTTPURLResponse(
        url: refreshedURL,
        statusCode: 200,
        httpVersion: nil,
        headerFields: ["Cache-Control": "max-age=3600"]
      )
    )
    responseCache.storeCachedResponse(
      CachedURLResponse(response: response, data: Data("refreshed".utf8)),
      for: refreshedRequest
    )
    let retainedResponse = try #require(
      HTTPURLResponse(
        url: retainedURL,
        statusCode: 200,
        httpVersion: nil,
        headerFields: ["Cache-Control": "max-age=3600"]
      )
    )
    responseCache.storeCachedResponse(
      CachedURLResponse(response: retainedResponse, data: Data("retained".utf8)),
      for: retainedRequest
    )
    let previousGeneration = cache.generation

    await cache.invalidate(urls: [refreshedURL])

    #expect(cache.generation == previousGeneration + 1)
    #expect(responseCache.cachedResponse(for: refreshedRequest) == nil)
    #expect(responseCache.cachedResponse(for: retainedRequest)?.data == Data("retained".utf8))
  }

  @Test("REQ-SRV-3: signing out leaves no cover's answer, whose address carries the login")
  func signOutForgetsCoverAnswers() throws {
    let responses = URLCache(memoryCapacity: 1 * 1_024 * 1_024, diskCapacity: 0)
    let cache = ArtworkImageCache(
      responseCache: responses, session: ArtworkURLCachePolicy.makeSession(cache: responses))
    let url = try #require(URL(string: "https://music.example.test/cover?t=token"))
    let request = ArtworkURLCachePolicy.request(for: url)
    let response = try #require(HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "max-age=3600"]))
    responses.storeCachedResponse(CachedURLResponse(response: response, data: Data("cover".utf8)), for: request)
    #expect(responses.cachedResponse(for: request) != nil)
    cache.forgetEverything()
    #expect(responses.cachedResponse(for: request) == nil)
  }

  @Test("REQ-UI-4: a decoded cover is available synchronously until it is invalidated")
  func decodedCoverIsAvailableSynchronously() async throws {
    let responseCache = URLCache(memoryCapacity: 1 * 1_024 * 1_024, diskCapacity: 0)
    let cache = ArtworkImageCache(
      responseCache: responseCache,
      session: ArtworkURLCachePolicy.makeSession(cache: responseCache)
    )
    let url = try #require(URL(string: "https://music.example.test/decoded?size=472"))
    let bitmap = try #require(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    let response = try #require(HTTPURLResponse(
      url: url, statusCode: 200, httpVersion: nil,
      headerFields: ["Cache-Control": "max-age=3600", "Content-Type": "image/png"]))
    responseCache.storeCachedResponse(
      CachedURLResponse(response: response, data: png),
      for: ArtworkURLCachePolicy.request(for: url))

    #expect(cache.cachedImage(for: url) == nil)
    let image = await cache.image(for: url)
    #expect(cache.cachedImage(for: url) === image)
    await cache.invalidate(urls: [url])
    #expect(cache.cachedImage(for: url) == nil)
  }

  @Test("coherent chromatic pixels win over neutral area and a smaller accent")
  func coherentChromaticPixelsWin() {
    let selection = ArtworkAccentSelector.select(from:
      Array(repeating: ArtworkPixel(red: 0.46, green: 0.46, blue: 0.46), count: 600)
        + Array(repeating: ArtworkPixel(red: 0.10, green: 0.38, blue: 0.78), count: 300)
        + Array(repeating: ArtworkPixel(red: 0.82, green: 0.08, blue: 0.05), count: 100)
    )

    #expect(selection.kind == .chromatic)
    #expect(selection.color.blue > selection.color.red)
    #expect(selection.color.blue > selection.color.green)
  }

  @Test("tiny colorful accents do not turn a grayscale cover chromatic")
  func tinyColorfulAccentsDoNotRecolorANeutralCover() {
    let selection = ArtworkAccentSelector.select(from:
      Array(repeating: ArtworkPixel(red: 0.42, green: 0.42, blue: 0.42), count: 980)
        + Array(repeating: ArtworkPixel(red: 0.88, green: 0.04, blue: 0.02), count: 20)
    )

    #expect(selection.kind != .chromatic)
    #expect(abs(selection.color.red - selection.color.blue) < 0.10)
  }

  @Test("grayscale artwork derives a usable neutral from its pixels")
  func grayscaleArtworkDerivesAUsableNeutral() {
    let selection = ArtworkAccentSelector.select(from:
      Array(repeating: ArtworkPixel(red: 0.08, green: 0.08, blue: 0.08), count: 700)
        + Array(repeating: ArtworkPixel(red: 0.34, green: 0.34, blue: 0.34), count: 300)
    )

    #expect(selection.kind == .neutral)
    #expect(selection.color != .fallback)
    #expect(abs(selection.color.red - selection.color.blue) < 0.02)
    #expect(selection.color.red > 0.30)
  }

  @Test("dark chromatic artwork is lifted without changing its hue family")
  func darkChromaticArtworkIsLifted() {
    let selection = ArtworkAccentSelector.select(from:
      Array(repeating: ArtworkPixel(red: 0.02, green: 0.06, blue: 0.20), count: 1_000)
    )

    #expect(selection.kind == .chromatic)
    #expect(selection.color.blue > selection.color.red)
    #expect(selection.color.blue > 0.30)
  }

  @Test("missing pixels use the brand color")
  func missingPixelsUseTheBrandColor() {
    let selection = ArtworkAccentSelector.select(from: [])

    #expect(selection == ArtworkAccentSelection(color: .fallback, kind: .brand))
  }

  @Test("fully black artwork uses the brand color")
  func fullyBlackArtworkUsesTheBrandColor() {
    let selection = ArtworkAccentSelector.select(from:
      Array(repeating: ArtworkPixel(red: 0, green: 0, blue: 0), count: 1_000)
    )

    #expect(selection == ArtworkAccentSelection(color: .fallback, kind: .brand))
  }

  @Test("repeated disconnected presentation updates do not publish changes")
  func disconnectedPresentationUpdatesAreStable() {
    let presentation = NowPlayingPresentationController()
    var changeCount = 0
    let observation = presentation.objectWillChange.sink { changeCount += 1 }
    for _ in 0..<3 {
      presentation.updateContext(
        window: nil, isApplicationActive: true, hasEstablishedConnection: false,
        playbackKey: nil, isPlaying: false)
    }
    #expect(changeCount == 0)
    withExtendedLifetime(observation) {}
  }

  @Test("repeated identical context while presented does not publish")
  func repeatedPresentedContextIsStable() {
    let presentation = NowPlayingPresentationController()
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:steady", isPlaying: true)
    presentation.present()
    #expect(presentation.isPresented)
    var changeCount = 0
    let observation = presentation.objectWillChange.sink { changeCount += 1 }
    for _ in 0..<3 {
      presentation.updateContext(
        window: nil, isApplicationActive: true, hasEstablishedConnection: true,
        playbackKey: "album:steady", isPlaying: true)
    }
    #expect(changeCount == 0)
    withExtendedLifetime(observation) {}
  }

  @Test("REQ-UI-3: a library step happens beneath Now Playing, which closes on the next turn")
  func navigationHappensBeneathNowPlaying() async throws {
    let suiteName = "CodaTests-NavigateBeneath-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:beneath", isPlaying: true)
    presentation.present()

    let navigation = LibraryNavigation()
    navigation.presentation = presentation
    navigation.open(.album("album-1"))
    #expect(navigation.path == [.album("album-1")])
    #expect(navigation.lastStep?.kind == .silent)
    #expect(navigation.lastStep?.arrival(reduceMotion: false) == nil)
    #expect(presentation.isPresented)
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
    #expect(!presentation.isPresented)
  }

  @Test("REQ-UI-3, BP-UI-1: Back closes Now Playing and leaves the page beneath it")
  func backClosesNowPlaying() throws {
    let suiteName = "CodaTests-BackCloses-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    let navigation = LibraryNavigation()
    navigation.presentation = presentation
    navigation.open(.album("album-1"))
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:back", isPlaying: true)
    presentation.present()
    #expect(presentation.isPresented)
    #expect(navigation.back())
    #expect(!presentation.isPresented)
    #expect(navigation.path == [.album("album-1")])
    #expect(!navigation.canGoForward)
  }

  @Test("BP-UI-13: opened again while it closes, Now Playing lets the queue column finish before it turns round")
  func queueColumnNeverTurnsRoundOnItsWay() async throws {
    let presentation = NowPlayingPresentationController()
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true, playbackKey: "album:a", isPlaying: false)
    presentation.present()
    #expect(presentation.coversQueueColumn)
    presentation.dismiss(isUserDismissal: false)
    #expect(!presentation.isPresented)
    #expect(presentation.coversQueueColumn)
    for _ in 0..<100 where presentation.coversQueueColumn { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!presentation.coversQueueColumn)
  }

  @Test("pausing keeps an active now playing presentation visible")
  func pausingKeepsAnActiveNowPlayingPresentationVisible() {
    let presentation = NowPlayingPresentationController()
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:playing", isPlaying: true)
    presentation.present()
    #expect(presentation.isPresented)

    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:playing", isPlaying: false)
    #expect(presentation.isPresented)
  }

  @Test("now playing automatic presentation preference persists")
  func nowPlayingAutomaticPresentationPreferencePersists() throws {
    let suiteName = "CodaTests-NowPlaying-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let presentation = NowPlayingPresentationController(defaults: defaults)
    #expect(presentation.automaticallyPresents)
    presentation.automaticallyPresents = false
    #expect(!NowPlayingPresentationController(defaults: defaults).automaticallyPresents)
  }

  @Test("manual now playing remains available when automatic presentation is off")
  func manualNowPlayingRemainsAvailableWhenAutomaticPresentationIsOff() throws {
    let suiteName = "CodaTests-ManualNowPlaying-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let presentation = NowPlayingPresentationController(defaults: defaults)
    presentation.automaticallyPresents = false
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:manual", isPlaying: true)
    presentation.present()
    #expect(presentation.isPresented)
  }

  @Test("inactive now playing delay caps remaining time")
  func inactiveNowPlayingDelayCapsRemainingTime() {
    #expect(NowPlayingAutomaticPresentationTiming.activeDelay == .seconds(60))
    #expect(NowPlayingAutomaticPresentationTiming.inactiveDelayCap == .seconds(15))
    #expect(
      NowPlayingAutomaticPresentationTiming.delayAfterBecomingInactive(
        remaining: .seconds(48)
      ) == .seconds(15)
    )
    #expect(
      NowPlayingAutomaticPresentationTiming.delayAfterBecomingInactive(
        remaining: .seconds(7)
      ) == .seconds(7)
    )
    #expect(
      NowPlayingAutomaticPresentationTiming.delayAfterBecomingInactive(
        remaining: nil
      ) == .seconds(15)
    )
  }

  @Test("album artwork overrides embedded track artwork")
  func albumArtworkOverridesEmbeddedTrackArtwork() {
    let song = RemoteSong(
      id: "1", title: "Track",
      albumId: "album-artwork", coverArt: "embedded-track-artwork")
    #expect(song.albumArtworkID == "album-artwork")
  }

  @Test("album artwork identity falls back to the album ID")
  func albumArtworkIdentityFallsBackToTheAlbumID() {
    #expect(
      RemoteAlbum(id: "album-id", name: "Album", coverArt: "canonical-artwork").artworkID
        == "canonical-artwork"
    )
    #expect(RemoteAlbum(id: "album-id", name: "Album").artworkID == "album-id")
  }

  @Test("a song read with its album goes into the queue with the album's cover")
  func queueEntriesHaveTheAlbumsCover() async throws {
    let session = await StubServer.connectedSession([
      "getAlbum": .reply { _ in
        #""album":{"id":"a","name":"A","coverArt":"al-a_1","song":[{"id":"1","title":"1","albumId":"a","coverArt":"mf-1"}]}"#
      }
    ])
    let songs = try await session.songs(of: [RemoteAlbum(id: "a", name: "A")])
    #expect(try session.queueEntries(for: songs).first?.cover?.id == "al-a_1")
    let alone = RemoteSong(id: "1", title: "1", albumId: "a", coverArt: "mf-1")
    #expect(try session.queueEntries(for: [alone]).first?.cover?.id == "a")
  }

  @Test("REQ-UI-6: dropped albums, discs and songs land before the target in the order dropped, with the album's cover")
  func droppedItems() async throws {
    let session = await StubServer.connectedSession([
      "getAlbum": .reply { _ in
        #""album":{"id":"a","name":"A","coverArt":"al-a_1","song":[{"id":"1","title":"1","albumId":"a","discNumber":1},{"id":"2","title":"2","albumId":"a","discNumber":2}]}"#
      },
      "getSong": .reply { _ in #""song":{"id":"3","title":"3","albumId":"b"}"# },
    ])
    let player = PlayerController(backend: TestPlaybackBackend())
    session.play(songs: [RemoteSong(id: "now", title: "Now"), RemoteSong(id: "last", title: "Last")], with: player)
    await session.insert(
      libraryItems: [.albumDisc("a", discNumber: 2), .song("3"), .album("a")], before: player.queue[1].id, into: player)
    #expect(player.queue.map(\.sourceID) == ["now", "2", "3", "1", "2", "last"])
    #expect(player.queue.map(\.cover?.id) == [nil, "al-a_1", "b", "al-a_1", "al-a_1", nil])
  }
}
