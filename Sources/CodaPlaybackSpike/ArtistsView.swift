import AppKit
import SwiftUI

/// What Artists shows.
struct ArtistLists: Equatable, Sendable {
  var recent: [RemoteArtist] = []
  var all: [BrowserSection<RemoteArtist>]?
}

struct ArtistsView: View {
  private static let gap: CGFloat = 24
  private static let recentAlbums = 100

  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(LibrarySearch.self) private var search
  let resetToken: UUID?

  @State private var lists: ArtistLists?
  @State private var filter = ""
  @State private var errorMessage: String?
  @State private var reloads = 0
  @State private var typed = (text: "", at: Date.distantPast)
  @State private var jump: Jump?
  @FocusState private var gridHasFocus: Bool
  @State private var hasTakenKeyboard = false

  var body: some View {
    // Coming back, the lists are there at once (REQ-LIB-7).
    let lists = lists ?? session.artistLists
    Group {
      if let all = lists.all {
        page(recent: lists.recent, all: all)
      } else if let errorMessage {
        LibraryErrorView(title: "Couldn't Load Artists", message: errorMessage) { reloads += 1 }
      } else {
        LibraryLoadingView(label: "Loading Artists…")
      }
    }
    .navigationTitle("Artists")
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction { reloads += 1 })
    .task(id: PageRead(resetToken: resetToken, reloads: reloads + session.libraryChanges)) { await load() }
    .afterPlays { await loadRecent() }
  }

  private func page(recent: [RemoteArtist], all: [BrowserSection<RemoteArtist>]) -> some View {
    let shown = BrowserFacts.filtered(all, by: filter)
    return ScrollViewReader { proxy in
      LibraryPage(spacing: 32) { width in
        if !recent.isEmpty { recentlyPlayed(recent, width: width) }
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            CountedHeading(title: "All Artists", count: all.reduce(0) { $0 + $1.items.count })
            Spacer(minLength: 16)
            FilterField(text: $filter)
              .frame(maxWidth: 240)
          }
          .frame(height: 28)
          if shown.isEmpty {
            Group {
              if filter.isEmpty {
                ContentUnavailableView("No Artists Yet", systemImage: "person.2")
              } else {
                ContentUnavailableView.search(text: filter)
              }
            }
            .insteadOfList()
          } else {
            grid(shown, width: width)
              .onKeyPress(phases: .down) { type($0, in: shown, width: width) }
              .task(id: jump) {
                // One jump for letters typed quickly.
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled, let jump { proxy.scrollTo(jump.lineID, anchor: .top) }
              }
          }
        }
      }
    }
  }

  private struct Jump: Equatable {
    let lineID: String
    /// Counts the names typed, so the same one jumps again after a scroll.
    let word: Int
  }

  private func recentlyPlayed(_ artists: [RemoteArtist], width: CGFloat) -> some View {
    let size: CGFloat = 104, gap: CGFloat = 24
    return PagedSection(
      title: "Recently Played", count: artists.count, pageSize: max(1, Int((width + gap) / (size + gap)))
    ) { range in
      HStack(alignment: .top, spacing: gap) {
        ForEach(artists[range]) { ArtistCircle(artist: $0, size: size, isPlaying: isPlaying($0)) }
      }
    }
  }

  private func grid(_ sections: [BrowserSection<RemoteArtist>], width: CGFloat) -> some View {
    let columns = ListColumns.count(width: width, gap: Self.gap)
    // Lines of a stack, not a grid: a jump far down a lazy grid with sections ends on an empty page.
    return LazyVStack(alignment: .leading, spacing: 4) {
      ForEach(BrowserFacts.lines(sections, columns: columns)) { line in
        if let title = line.title {
          BrowserHeading(title: title)
        } else {
          HStack(spacing: Self.gap) {
            ForEach(line.items) { ArtistRow(artist: $0, isPlaying: isPlaying($0)) }
            ForEach(line.items.count..<columns, id: \.self) { _ in
              Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
          }
        }
      }
    }
    // The grid takes the letters typed while no artist is open and no field has the keyboard.
    .focusable()
    .focused($gridHasFocus)
    .onAppear {
      // Only once: it also comes back while a filter is typed.
      if !hasTakenKeyboard { takeKeyboard() }
      hasTakenKeyboard = true
    }
    .onChange(of: navigation.path.isEmpty) { takeKeyboard() }
  }

  /// Clearing the toolbar's search brings this page back while the field still has the keyboard.
  private func takeKeyboard() { gridHasFocus = navigation.path.isEmpty && !search.fieldIsFocused }

  /// nil: not the artist playing.
  private func isPlaying(_ artist: RemoteArtist) -> Bool? {
    guard let entry = player.currentEntry,
      entry.albumArtists.isEmpty
        ? entry.albumArtistName == artist.name : entry.albumArtists.contains(where: { $0.id == artist.id })
    else { return nil }
    return player.isPlaying
  }

  /// Letters typed within a second of each other make one name; a space counts inside one.
  private func type(_ press: KeyPress, in sections: [BrowserSection<RemoteArtist>], width: CGFloat) -> KeyPress.Result {
    let now = Date()
    let goesOn = !typed.text.isEmpty && now.timeIntervalSince(typed.at) < 1
    guard press.modifiers.isDisjoint(with: [.command, .control, .option]), !press.characters.isEmpty,
      press.characters.unicodeScalars.allSatisfy({
        CharacterSet.alphanumerics.contains($0)
          || (goesOn && CharacterSet.whitespaces.union(.punctuationCharacters).contains($0))
      })
    else { return .ignored }
    typed = (goesOn ? typed.text + press.characters : press.characters, now)
    if let artist = BrowserFacts.typed(typed.text, in: sections) {
      let word = (jump?.word ?? 0) + (goesOn ? 0 : 1)
      let lines = BrowserFacts.lines(sections, columns: ListColumns.count(width: width, gap: Self.gap))
      if let line = lines.first(where: { $0.items.contains { $0.id == artist.id } }) {
        jump = Jump(lineID: line.id, word: word)
      }
    }
    return .handled
  }

  private func load() async {
    guard let request = session.sessionRequestContext() else { return }
    errorMessage = nil
    do {
      async let albums = request.client.albums(.recentlyPlayed, size: Self.recentAlbums)
      let artists = try await request.client.artists()
      // Without the recent albums the page still has all artists.
      let recent = try? await albums
      let read = await Self.lists(artists: artists, recentAlbums: recent ?? [])
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      show(read)
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      errorMessage = error.localizedDescription
    }
  }

  /// A play changes only the artists played last.
  private func loadRecent() async {
    guard let all = (lists ?? session.artistLists).all, let request = session.sessionRequestContext(),
      let albums = try? await request.client.albums(.recentlyPlayed, size: Self.recentAlbums),
      !Task.isCancelled, session.isCurrent(request)
    else { return }
    show(ArtistLists(recent: BrowserFacts.recentArtists(of: albums, in: all.flatMap(\.items)), all: all))
  }

  private func show(_ read: ArtistLists) {
    if read != session.artistLists { session.artistLists = read }
    if read != lists { lists = read }
  }

  /// Off the main thread: a library can have thousands of artists.
  @concurrent
  private static func lists(artists: [RemoteArtist], recentAlbums: [RemoteAlbum]) async -> ArtistLists {
    ArtistLists(
      recent: BrowserFacts.recentArtists(of: recentAlbums, in: artists),
      all: BrowserFacts.artistSections(artists))
  }
}

/// The system's search field in the page. A bridge: SwiftUI's only search field belongs to the toolbar, where Coda's
/// Search is (BP-UI-3).
private struct FilterField: NSViewRepresentable {
  @Binding var text: String

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = "Filter"
    field.setAccessibilityLabel("Filter Artists")
    field.sendsSearchStringImmediately = true
    field.target = context.coordinator
    field.action = #selector(Coordinator.changed(_:))
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.text = $text
    if field.stringValue != text { field.stringValue = text }
  }

  func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

  @MainActor
  final class Coordinator: NSObject {
    var text: Binding<String>

    init(text: Binding<String>) { self.text = text }

    /// Each keystroke, and the field's own clearing with Esc or ⓧ.
    @objc func changed(_ field: NSSearchField) { text.wrappedValue = field.stringValue }
  }
}

/// An artist's picture and the name under it.
struct ArtistCircle: View {
  @EnvironmentObject private var session: AppSession
  let artist: RemoteArtist
  let size: CGFloat
  var isPlaying: Bool?
  /// The artist is who was searched for.
  var isMatch = false
  @Environment(ThemeModel.self) private var theme

  var body: some View {
    ArtistButton(artist: artist, isPlaying: isPlaying, isMatch: isMatch) {
      VStack(spacing: 8) {
        ArtworkImage(url: session.artworkURL(id: artist.coverArt, purpose: .small), missingSymbol: "person.fill", isCircle: true)
          .frame(width: size, height: size)
        PlayingTitle(
          title: artist.name, isPlaying: isPlaying, size: 13, weight: .medium,
          ink: isMatch ? theme.page.text : CodaInk.primary
        )
          .frame(width: size + 16)
          .padding(.horizontal, -8)
      }
    }
  }
}

struct ArtistRow: View {
  @EnvironmentObject private var session: AppSession
  let artist: RemoteArtist
  let isPlaying: Bool?
  @State private var isHovered = false

  var body: some View {
    ArtistButton(artist: artist, isPlaying: isPlaying) {
      HStack(spacing: 12) {
        ArtworkImage(url: session.artworkURL(id: artist.coverArt, purpose: .small), missingSymbol: "person.fill", isCircle: true)
          .frame(width: 44, height: 44)
        VStack(alignment: .leading, spacing: 2) {
          PlayingTitle(title: artist.name, isPlaying: isPlaying, size: 15)
          Text(artist.albumCount.map { countLabel($0, "album") } ?? " ")
            .font(.system(size: 12))
            .foregroundStyle(CodaInk.secondary)
        }
        Spacer(minLength: 0)
      }
      .frame(height: 56)
    }
    .hoverPlate(isHovered)
    .onHover { isHovered = $0 }
  }
}

/// A click opens the artist; with the artist's menu and drag (BP-UI-5).
private struct ArtistButton<Label: View>: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  @Environment(LibraryNavigation.self) private var navigation
  let artist: RemoteArtist
  let isPlaying: Bool?
  var isMatch = false
  @ViewBuilder let label: Label

  var body: some View {
    let button = Button(action: open) {
      label.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled(false)
    .accessibilityLabel([artist.name, artist.albumCount.map { countLabel($0, "album") }].compactMap { $0 }.joined(separator: ", "))
    .accessibilityValue(rowAccessibilityValue(isPlaying: isPlaying, isMatch: isMatch))
    // Various Artists isn't played as a whole (BP-UI-8).
    if artist.isVariousArtists {
      button.contextMenu { showArtist }
    } else {
      button
        .accessibilityAction(named: "Play") { perform(.play) }
        .contextMenu {
          Button("Play", systemImage: "play") { perform(.play) }
          if artist.albumCount != 1 {
            Button("Play Newest", systemImage: "sparkles") { perform(.play, newestFirst: true) }
          }
          Button("Shuffle", systemImage: "shuffle") { perform(.shuffle) }
          QueueAddItems(playNext: { perform(.playNext) }, addToQueue: { perform(.addToQueue) })
          Divider()
          showArtist
        }
        .artistDragSource(artist.id)
    }
  }

  private var showArtist: some View { Button("Show Artist", systemImage: "person", action: open) }

  private func open() { navigation.open(.artist(artist.id)) }

  private func perform(_ action: QueueAction, newestFirst: Bool = false) {
    session.perform(action, artistID: artist.id, newestFirst: newestFirst, in: player)
  }
}
