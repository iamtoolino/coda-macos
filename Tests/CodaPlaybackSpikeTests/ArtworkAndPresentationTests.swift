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

  @Test("artwork purposes use one browsing size and one Retina presentation size")
  func artworkPurposesUseOneBrowsingSizeAndOneRetinaPresentationSize() {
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
    #expect(cache.cachedImage(for: nil) == nil)
    let image = await cache.image(for: url)
    #expect(cache.cachedImage(for: url) === image)
    await cache.invalidate(urls: [url])
    #expect(cache.cachedImage(for: url) == nil)
  }

  @Test("queue entries keep browsing and now playing artwork separate")
  func queueEntriesKeepBrowsingAndNowPlayingArtworkSeparate() {
    let browsingURL = URL(string: "https://example.test/cover?size=472")!
    let nowPlayingURL = URL(string: "https://example.test/cover?size=1200")!
    let entry = QueueEntry(
      sourceID: "song",
      url: URL(string: "https://example.test/song")!,
      artworkURL: browsingURL,
      nowPlayingArtworkURL: nowPlayingURL,
      title: "Song"
    )
    #expect(entry.artworkURL == browsingURL)
    #expect(entry.nowPlayingArtworkURL == nowPlayingURL)
  }

  @Test("playback artwork preparation is independent of mounted views")
  func playbackArtworkPreparationIsIndependentOfMountedViews() async throws {
    let browsingURL = URL(string: "https://example.test/current?size=472")!
    let nowPlayingURL = URL(string: "https://example.test/current?size=1200")!
    let nextURL = URL(string: "https://example.test/next?size=1200")!
    let browsingImage = NSImage(size: NSSize(width: 472, height: 472))
    let nowPlayingImage = NSImage(size: NSSize(width: 1_200, height: 1_200))
    let nextImage = NSImage(size: NSSize(width: 1_200, height: 1_200))
    let session = AppSession(loadCredentials: false)
    let player = PlayerController(backend: TestPlaybackBackend())
    let treatments = ArtworkTreatmentSettings()
    let suiteName = "CodaTests-PlaybackArtwork-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    var requestedURLs: [URL] = []
    let coordinator = PlaybackArtworkCoordinator(
      session: session,
      player: player,
      treatments: treatments,
      presentation: presentation,
      navigation: LibraryNavigation(),
      imageLoader: { url in
        if let url { requestedURLs.append(url) }
        if url == browsingURL { return browsingImage }
        if url == nowPlayingURL { return nowPlayingImage }
        if url == nextURL { return nextImage }
        return CodaPlaceholderArtwork.image
      }
    )
    let current = QueueEntry(
      sourceID: "current",
      url: URL(string: "https://example.test/current-song")!,
      artworkURL: browsingURL,
      nowPlayingArtworkURL: nowPlayingURL,
      title: "Current",
      albumID: "current-album"
    )
    let next = QueueEntry(
      sourceID: "next",
      url: URL(string: "https://example.test/next-song")!,
      artworkURL: nextURL,
      nowPlayingArtworkURL: nextURL,
      title: "Next",
      albumID: "next-album"
    )

    player.replaceQueue([current, next], startsPlaying: false)
    for _ in 0..<20 where presentation.preparedTheme?.playbackKey != "album:current-album" {
      await Task.yield()
    }

    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "current-album"))
    #expect(treatments.artwork === browsingImage)
    #expect(presentation.preparedTheme?.artwork === nowPlayingImage)
    #expect(Set(requestedURLs).isSuperset(of: [browsingURL, nowPlayingURL, nextURL]))

    player.clear()
    await Task.yield()
    #expect(presentation.preparedTheme == nil)
    withExtendedLifetime(coordinator) {}
  }

  @Test("queue replacement holds the previous playback theme until the next is ready")
  func queueReplacementPreservesPreparedTheme() async throws {
    let artworkAURL = URL(string: "https://example.test/a?size=472")!
    let nowPlayingAURL = URL(string: "https://example.test/a?size=1200")!
    let artworkBURL = URL(string: "https://example.test/b?size=472")!
    let nowPlayingBURL = URL(string: "https://example.test/b?size=1200")!
    let artworkA = NSImage(size: NSSize(width: 1_200, height: 1_200))
    let artworkB = NSImage(size: NSSize(width: 1_200, height: 1_200))
    let session = AppSession(loadCredentials: false)
    let player = PlayerController(backend: TestPlaybackBackend())
    let treatments = ArtworkTreatmentSettings()
    let suiteName = "CodaTests-QueueReplacementTheme-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    let coordinator = PlaybackArtworkCoordinator(
      session: session,
      player: player,
      treatments: treatments,
      presentation: presentation,
      navigation: LibraryNavigation(),
      imageLoader: { url in
        if url == artworkBURL || url == nowPlayingBURL {
          try? await Task.sleep(for: .milliseconds(100))
          return artworkB
        }
        return artworkA
      }
    )
    var longQueue = (0..<9).map { index in
      QueueEntry(
        sourceID: "old-\(index)",
        url: URL(string: "https://example.test/old-\(index)")!,
        title: "Old \(index)"
      )
    }
    longQueue.append(
      QueueEntry(
        sourceID: "a",
        url: URL(string: "https://example.test/a-song")!,
        artworkURL: artworkAURL,
        nowPlayingArtworkURL: nowPlayingAURL,
        title: "A",
        albumID: "album-a"
      )
    )
    let shortQueue = [
      QueueEntry(
        sourceID: "b",
        url: URL(string: "https://example.test/b-song")!,
        artworkURL: artworkBURL,
        nowPlayingArtworkURL: nowPlayingBURL,
        title: "B",
        albumID: "album-b"
      )
    ]

    player.replaceQueue(longQueue, startAt: 9, startsPlaying: false)
    for _ in 0..<20 where presentation.preparedTheme?.playbackKey != "album:album-a" {
      await Task.yield()
    }
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "album-a"))
    #expect(presentation.preparedTheme?.artwork === artworkA)
    #expect(treatments.artwork === artworkA)

    player.replaceQueue(shortQueue, startsPlaying: false)
    await Task.yield()

    #expect(presentation.preparedTheme?.artwork === artworkA)

    for _ in 0..<30 where presentation.preparedTheme?.playbackKey != "album:album-b" {
      try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(presentation.preparedTheme?.artwork === artworkB)
    withExtendedLifetime(coordinator) {}
  }

  @Test("entering an album's final track does not republish its artwork")
  func finalTrackLookaheadDoesNotRepublishCurrentArtwork() async throws {
    let artworkAURL = URL(string: "https://example.test/a?size=472")!
    let nowPlayingAURL = URL(string: "https://example.test/a?size=1200")!
    let nowPlayingBURL = URL(string: "https://example.test/b?size=1200")!
    let session = AppSession(loadCredentials: false)
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let treatments = ArtworkTreatmentSettings()
    let suiteName = "CodaTests-FinalTrackArtwork-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    var requestedURLs: [URL] = []
    let coordinator = PlaybackArtworkCoordinator(
      session: session,
      player: player,
      treatments: treatments,
      presentation: presentation,
      navigation: LibraryNavigation(),
      imageLoader: { url in
        if let url { requestedURLs.append(url) }
        return NSImage(size: NSSize(width: 1_200, height: 1_200))
      }
    )
    let trackEleven = QueueEntry(
      sourceID: "a-11",
      url: URL(string: "https://example.test/a-11")!,
      artworkURL: artworkAURL,
      nowPlayingArtworkURL: nowPlayingAURL,
      title: "Track 11",
      albumID: "album-a"
    )
    let trackTwelve = QueueEntry(
      sourceID: "a-12",
      url: URL(string: "https://example.test/a-12")!,
      artworkURL: artworkAURL,
      nowPlayingArtworkURL: nowPlayingAURL,
      title: "Track 12",
      albumID: "album-a"
    )
    let nextAlbum = QueueEntry(
      sourceID: "b-1",
      url: URL(string: "https://example.test/b-1")!,
      nowPlayingArtworkURL: nowPlayingBURL,
      title: "Next Album",
      albumID: "album-b"
    )

    player.replaceQueue([trackEleven, trackTwelve, nextAlbum], startsPlaying: true)
    for _ in 0..<20 where presentation.preparedTheme?.playbackKey != "album:album-a" {
      await Task.yield()
    }
    let initialTheme = try #require(presentation.preparedTheme)
    let initialArtwork = try #require(initialTheme.artwork)

    backend.emit(.automaticallyAdvanced)
    for _ in 0..<20 where !requestedURLs.contains(nowPlayingBURL) {
      await Task.yield()
    }

    #expect(player.currentEntry?.sourceID == "a-12")
    #expect(presentation.preparedTheme?.id == initialTheme.id)
    #expect(presentation.preparedTheme?.artwork === initialArtwork)
    #expect(requestedURLs.contains(nowPlayingBURL))
    withExtendedLifetime(coordinator) {}
  }

  @Test("advancing to another album prepares that album's Now Playing artwork")
  func advancingToAnotherAlbumPreparesItsArtwork() async throws {
    let nowPlayingAURL = URL(string: "https://example.test/a?size=1440")!
    let nowPlayingBURL = URL(string: "https://example.test/b?size=1440")!
    let artworkA = NSImage(size: NSSize(width: 10, height: 10))
    let artworkB = NSImage(size: NSSize(width: 20, height: 20))
    let session = AppSession(loadCredentials: false)
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let treatments = ArtworkTreatmentSettings()
    let suiteName = "CodaTests-AdvanceTheme-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    let coordinator = PlaybackArtworkCoordinator(
      session: session,
      player: player,
      treatments: treatments,
      presentation: presentation,
      navigation: LibraryNavigation(),
      imageLoader: { url in url == nowPlayingBURL ? artworkB : artworkA }
    )
    let a = QueueEntry(
      sourceID: "a", url: URL(string: "https://example.test/a-song")!,
      nowPlayingArtworkURL: nowPlayingAURL, title: "A", albumID: "album-a")
    let b = QueueEntry(
      sourceID: "b", url: URL(string: "https://example.test/b-song")!,
      nowPlayingArtworkURL: nowPlayingBURL, title: "B", albumID: "album-b")

    player.replaceQueue([a, b], startsPlaying: true)
    for _ in 0..<50 where presentation.preparedTheme?.playbackKey != "album:album-a" {
      await Task.yield()
    }
    #expect(presentation.preparedTheme?.artwork === artworkA)

    backend.emit(.automaticallyAdvanced)
    for _ in 0..<50 where presentation.preparedTheme?.playbackKey != "album:album-b" {
      await Task.yield()
    }
    #expect(player.currentEntry?.sourceID == "b")
    #expect(presentation.preparedTheme?.playbackKey == "album:album-b")
    #expect(presentation.preparedTheme?.artwork === artworkB)
    withExtendedLifetime(coordinator) {}
  }

  private static func centerColor(_ image: NSImage) -> (Double, Double, Double)? {
    guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let color = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
    else { return nil }
    return (Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
  }

  @Test("advancing with the real artwork cache prepares the new album's artwork")
  func advancingWithRealCachePreparesNewArtwork() async throws {
    func pngURL(_ name: String, _ color: NSColor) throws -> URL {
      let image = NSImage(size: NSSize(width: 64, height: 64))
      image.lockFocus(); color.setFill(); NSRect(x: 0, y: 0, width: 64, height: 64).fill()
      image.unlockFocus()
      let tiff = try #require(image.tiffRepresentation)
      let rep = try #require(NSBitmapImageRep(data: tiff))
      let data = try #require(rep.representation(using: .png, properties: [:]))
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("coda-test-\(name)-\(UUID().uuidString).png")
      try data.write(to: url)
      return url
    }
    let urlA = try pngURL("a", NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    let urlB = try pngURL("b", NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    let urlC = try pngURL("c", NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
    let session = AppSession(loadCredentials: false)
    let backend = TestPlaybackBackend()
    let player = PlayerController(backend: backend)
    let treatments = ArtworkTreatmentSettings()
    let suiteName = "CodaTests-RealCacheTheme-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let presentation = NowPlayingPresentationController(defaults: defaults)
    let coordinator = PlaybackArtworkCoordinator(
      session: session, player: player, treatments: treatments, presentation: presentation,
      navigation: LibraryNavigation())
    let entries = [("a", urlA), ("b", urlB), ("c", urlC)].map { id, url in
      QueueEntry(
        sourceID: id, url: URL(string: "https://example.test/\(id)-song")!,
        artworkURL: url, nowPlayingArtworkURL: url, title: id, albumID: "album-\(id)")
    }

    player.replaceQueue(entries, startsPlaying: true)
    for step in ["a", "b", "c"] {
      if step != "a" { backend.emit(.automaticallyAdvanced) }
      for _ in 0..<200 where presentation.preparedTheme?.playbackKey != "album:album-\(step)" {
        try await Task.sleep(for: .milliseconds(5))
      }
      #expect(player.currentEntry?.sourceID == step)
      #expect(presentation.preparedTheme?.playbackKey == "album:album-\(step)")
      // Compare the dominant channel; colour-space conversion shifts exact values.
      let shownColor = presentation.preparedTheme?.artwork.flatMap(Self.centerColor)
      let dominant = shownColor.map { c in c.0 >= max(c.1, c.2) ? "a" : c.2 >= c.1 ? "b" : "c" }
      #expect(dominant == step, "step \(step) showed \(String(describing: shownColor))")
    }
    withExtendedLifetime(coordinator) {}
  }

  @Test("same album identity can repair stale artwork treatment")
  func sameAlbumIdentityCanRepairStaleArtworkTreatment() {
    let treatments = ArtworkTreatmentSettings()
    let staleImage = NSImage(size: NSSize(width: 1, height: 1))
    let currentImage = NSImage(size: NSSize(width: 2, height: 2))
    let staleAccent = ArtworkColor(red: 0.7, green: 0.2, blue: 0.1)
    let currentAccent = ArtworkColor(red: 0.1, green: 0.6, blue: 0.9)

    treatments.rememberAlbumArtwork(staleImage, accent: staleAccent, identity: "album")
    treatments.applyDisplayContext(.album("album"))
    treatments.rememberAlbumArtwork(currentImage, accent: currentAccent, identity: "album")
    treatments.applyDisplayContext(.album("album"))

    #expect(treatments.artwork === currentImage)
    #expect(treatments.accent == currentAccent)
  }

  @Test("remembering hidden playback artwork preserves displayed album")
  func rememberingHiddenPlaybackArtworkPreservesDisplayedAlbum() {
    let treatments = ArtworkTreatmentSettings()
    let displayedImage = NSImage(size: NSSize(width: 1, height: 1))
    let playbackImage = NSImage(size: NSSize(width: 2, height: 2))
    let displayedAccent = ArtworkColor(red: 0.1, green: 0.3, blue: 0.8)
    let playbackAccent = ArtworkColor(red: 0.8, green: 0.2, blue: 0.1)

    treatments.rememberAlbumArtwork(
      displayedImage, accent: displayedAccent, identity: "displayed")
    treatments.applyDisplayContext(.album("displayed"))
    treatments.rememberPlaybackArtwork(
      playbackImage, accent: playbackAccent, identity: "playing")

    #expect(treatments.artwork === displayedImage)
    #expect(treatments.accent == displayedAccent)

    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "playing"))
    #expect(treatments.artwork === playbackImage)
    #expect(treatments.accent == playbackAccent)
  }

  @Test("non-album navigation centrally restores matching playback theme")
  func nonAlbumNavigationCentrallyRestoresMatchingPlaybackTheme() {
    let treatments = ArtworkTreatmentSettings()
    let playbackImage = NSImage(size: NSSize(width: 2, height: 2))
    let albumImage = NSImage(size: NSSize(width: 3, height: 3))
    let playbackAccent = ArtworkColor(red: 0.1, green: 0.3, blue: 0.9)
    let albumAccent = ArtworkColor(red: 0.9, green: 0.2, blue: 0.1)

    treatments.rememberPlaybackArtwork(
      playbackImage, accent: playbackAccent, identity: "blue-playing")
    treatments.rememberAlbumArtwork(
      albumImage, accent: albumAccent, identity: "red-album")
    treatments.applyDisplayContext(.album("red-album"))
    #expect(treatments.artwork === albumImage)

    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "blue-playing"))
    #expect(treatments.artwork === playbackImage)
    #expect(treatments.accent == playbackAccent)
    #expect(treatments.displayedIdentity == "blue-playing")
  }

  @Test("pending themes hold the previous valid treatment")
  func pendingThemesHoldThePreviousValidTreatment() {
    let treatments = ArtworkTreatmentSettings()
    let playbackImage = NSImage(size: NSSize(width: 2, height: 2))
    let playbackAccent = ArtworkColor(red: 0.1, green: 0.3, blue: 0.9)
    treatments.rememberPlaybackArtwork(
      playbackImage, accent: playbackAccent, identity: "playing")
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "playing"))
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "stale"))

    #expect(treatments.artwork === playbackImage)
    #expect(treatments.accent == playbackAccent)
    #expect(treatments.displayedIdentity == "playing")

    treatments.applyDisplayContext(
      .resolve(
        hasEstablishedConnection: true,
        displayedAlbumID: nil,
        playbackIdentity: "playing"
      ))
    #expect(treatments.artwork === playbackImage)
    #expect(treatments.accent == playbackAccent)

    treatments.applyDisplayContext(.album("red-pending"))
    #expect(treatments.artwork === playbackImage)

    let albumImage = NSImage(size: NSSize(width: 3, height: 3))
    let albumAccent = ArtworkColor(red: 0.9, green: 0.2, blue: 0.1)
    treatments.rememberAlbumArtwork(
      albumImage, accent: albumAccent, identity: "red-pending")
    treatments.applyDisplayContext(.album("red-pending"))
    #expect(treatments.artwork === albumImage)
    #expect(treatments.accent == albumAccent)
  }

  @Test("late playback artwork cannot replace the disconnected brand theme")
  func latePlaybackArtworkCannotReplaceTheDisconnectedBrandTheme() {
    let treatments = ArtworkTreatmentSettings()
    let initialArtwork = NSImage(size: NSSize(width: 2, height: 2))
    let lateArtwork = NSImage(size: NSSize(width: 3, height: 3))

    treatments.rememberPlaybackArtwork(
      initialArtwork,
      accent: ArtworkColor(red: 0.2, green: 0.4, blue: 0.8),
      identity: "playing"
    )
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "playing"))
    treatments.applyDisplayContext(.brand)

    treatments.rememberPlaybackArtwork(
      lateArtwork,
      accent: ArtworkColor(red: 0.7, green: 0.2, blue: 0.1),
      identity: "playing"
    )
    treatments.applyDisplayContext(
      .resolve(
        hasEstablishedConnection: false,
        displayedAlbumID: nil,
        playbackIdentity: "playing"
      )
    )

    #expect(treatments.artwork == nil)
    #expect(treatments.accent == .fallback)
    #expect(treatments.displayedIdentity == nil)
  }

  @Test("empty playback context uses the static Coda brand theme")
  func emptyPlaybackContextUsesTheStaticCodaBrandTheme() {
    let treatments = ArtworkTreatmentSettings()
    let playbackImage = NSImage(size: NSSize(width: 2, height: 2))
    treatments.rememberPlaybackArtwork(
      playbackImage,
      accent: ArtworkColor(red: 0.1, green: 0.3, blue: 0.9),
      identity: "playing"
    )
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: "playing"))
    treatments.applyDisplayContext(.standard(activePlaybackIdentity: nil))
    #expect(treatments.artwork == nil)
    #expect(treatments.accent == .fallback)
    #expect(treatments.displayedIdentity == nil)
  }

  @Test("generated Coda cover extracts a warm tint")
  func generatedCodaCoverExtractsAWarmTint() async {
    let accent = await AlbumArtworkLoader.extractAccent(from: CodaPlaceholderArtwork.image)
    #expect(accent.red > accent.green)
    #expect(accent.green > accent.blue)
    #expect(accent.red - accent.blue > 0.01)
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
    presentation.prepare(playbackKey: "album:steady", artwork: nil, accent: .fallback)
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
    presentation.prepare(playbackKey: "album:handoff", artwork: nil, accent: .fallback)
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
    presentation.prepare(playbackKey: "album:handoff", artwork: nil, accent: .fallback)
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
    presentation.prepare(playbackKey: "album:beneath", artwork: nil, accent: .fallback)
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
    presentation.prepare(playbackKey: "album:back", artwork: nil, accent: .fallback)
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
    presentation.prepare(
      playbackKey: "album:playing",
      artwork: NSImage(size: NSSize(width: 2, height: 2)),
      accent: ArtworkColor(red: 0.7, green: 0.3, blue: 0.2)
    )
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

  @Test("now playing holds the previous theme while the next theme prepares")
  func nowPlayingHoldsThePreviousThemeWhileTheNextThemePrepares() throws {
    let presentation = NowPlayingPresentationController()
    let firstArtwork = NSImage(size: NSSize(width: 2, height: 2))
    let secondArtwork = NSImage(size: NSSize(width: 3, height: 3))
    presentation.prepare(
      playbackKey: "album:first",
      artwork: firstArtwork,
      accent: ArtworkColor(red: 0.2, green: 0.4, blue: 0.7)
    )
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:first", isPlaying: true)
    presentation.present()

    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: "album:second", isPlaying: true)

    let pendingTheme = try #require(presentation.preparedTheme)
    #expect(pendingTheme.playbackKey == "album:first")
    #expect(pendingTheme.artwork === firstArtwork)

    presentation.prepare(
      playbackKey: "album:second",
      artwork: secondArtwork,
      accent: ArtworkColor(red: 0.8, green: 0.3, blue: 0.1)
    )

    let replacementTheme = try #require(presentation.preparedTheme)
    #expect(replacementTheme.playbackKey == "album:second")
    #expect(replacementTheme.artwork === secondArtwork)

    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: nil, isPlaying: false)
    #expect(presentation.preparedTheme == nil)
  }

  @Test("empty now playing context does not republish an empty theme")
  func emptyNowPlayingContextDoesNotRepublishAnEmptyTheme() {
    let presentation = NowPlayingPresentationController()
    var themePublicationCount = 0
    let observation = presentation.$preparedTheme.dropFirst().sink { _ in
      themePublicationCount += 1
    }

    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: nil, isPlaying: false)
    presentation.updateContext(
      window: nil, isApplicationActive: true, hasEstablishedConnection: true,
      playbackKey: nil, isPlaying: false)

    #expect(themePublicationCount == 0)
    withExtendedLifetime(observation) {}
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
    presentation.prepare(
      playbackKey: "album:manual",
      artwork: NSImage(size: NSSize(width: 2, height: 2)),
      accent: ArtworkColor(red: 0.7, green: 0.3, blue: 0.2)
    )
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
