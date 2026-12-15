import AppKit
import AudioToolbox
import Combine
import Foundation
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

  @Test("collection hero metrics preserve narrow and wide layouts")
  func collectionHeroMetricsPreserveNarrowAndWideLayouts() {
    let narrow = CollectionHeroMetrics(width: 430)
    #expect(narrow.artworkSize == 188)
    #expect(narrow.spacing == 18)
    #expect(narrow.trailingPadding == 20)
    #expect(narrow.height == 240)

    let wide = CollectionHeroMetrics(width: 900)
    #expect(wide.artworkSize == 236)
    #expect(wide.spacing == 26)
    #expect(wide.trailingPadding == 42)
    #expect(wide.height == 288)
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
    await cache.invalidateAll()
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

  @Test("handoff reveal holds Now Playing until the matching Home layout is ready")
  func handoffRevealWaitsForMatchingLayout() throws {
    let presentation = NowPlayingPresentationController()
    #expect(!presentation.beginHandoffReveal())
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:handoff", isPlaying: true)
    presentation.present()
    #expect(!presentation.beginHandoffReveal())
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:handoff", isPlaying: false)
    #expect(presentation.beginHandoffReveal())
    let oldRequest = try #require(presentation.handoffRevealRequest)
    #expect(presentation.isPresented)
    #expect(presentation.beginHandoffReveal())
    let currentRequest = try #require(presentation.handoffRevealRequest)
    presentation.completeHandoffReveal(oldRequest)
    #expect(presentation.isPresented)
    presentation.completeHandoffReveal(currentRequest)
    #expect(!presentation.isPresented)
    #expect(presentation.handoffRevealRequest == nil)
  }

  @Test("cancelled handoff reveal cannot dismiss Now Playing")
  func cancelledHandoffRevealDoesNotDismiss() throws {
    let presentation = NowPlayingPresentationController()
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:handoff", isPlaying: false)
    presentation.present()
    #expect(presentation.beginHandoffReveal())
    let request = try #require(presentation.handoffRevealRequest)
    presentation.cancelHandoffReveal()
    presentation.completeHandoffReveal(request)
    #expect(presentation.isPresented)
    presentation.dismiss()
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

  @Test("canonical album artwork is preserved when songs enter the queue")
  func canonicalAlbumArtworkIsPreservedForQueueEntries() throws {
    let firstSong = RemoteSong(
      id: "1", title: "Track",
      albumId: "album-id", coverArt: "embedded-track-artwork")
    let secondSong = RemoteSong(
      id: "2", title: "Another Track",
      albumId: "another-album-id", coverArt: "another-embedded-artwork")

    #expect(
      AppSession.resolvedAlbumArtworkID(
        for: firstSong,
        canonicalAlbumArtworkID: "single-album-artwork",
        canonicalAlbumArtworkIDsBySongID: ["1": "mapped-album-artwork"]
      ) == "mapped-album-artwork"
    )
    #expect(
      AppSession.resolvedAlbumArtworkID(
        for: secondSong,
        canonicalAlbumArtworkID: "single-album-artwork",
        canonicalAlbumArtworkIDsBySongID: ["1": "mapped-album-artwork"]
      ) == "single-album-artwork"
    )
    #expect(
      AppSession.resolvedAlbumArtworkID(
        for: secondSong,
        canonicalAlbumArtworkID: nil,
        canonicalAlbumArtworkIDsBySongID: ["1": "mapped-album-artwork"]
      ) == "another-album-id"
    )

    let configuration = try NavidromeConfiguration(
      server: "https://music.example.test",
      username: "user",
      password: "password"
    )
    let resolvedID = try #require(
      AppSession.resolvedAlbumArtworkID(
        for: firstSong,
        canonicalAlbumArtworkID: nil,
        canonicalAlbumArtworkIDsBySongID: ["1": "al-album123_abcd"]
      )
    )
    let browsingURL = try configuration.coverArtURL(
      id: resolvedID,
      size: ArtworkPurpose.standard.rawValue,
      salt: "browsing"
    )
    let nowPlayingURL = try configuration.coverArtURL(
      id: resolvedID,
      size: ArtworkPurpose.nowPlaying.rawValue,
      salt: "now-playing"
    )
    let browsingParameters = try #require(
      URLComponents(url: browsingURL, resolvingAgainstBaseURL: false)?.queryItems
    )
    let nowPlayingParameters = try #require(
      URLComponents(url: nowPlayingURL, resolvingAgainstBaseURL: false)?.queryItems
    )

    #expect(browsingParameters.first(where: { $0.name == "id" })?.value == resolvedID)
    #expect(nowPlayingParameters.first(where: { $0.name == "id" })?.value == resolvedID)
    #expect(browsingParameters.first(where: { $0.name == "size" })?.value == "472")
    #expect(nowPlayingParameters.first(where: { $0.name == "size" })?.value == "1440")
  }
}
