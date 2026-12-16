import SwiftUI

/// What Albums shows of one sort.
struct AlbumList: Equatable, Sendable {
  let kind: AlbumCollectionKind
  let sections: [BrowserSection<RemoteAlbum>]
  /// Of the whole sort, also while only its first page has been read; nil when the server doesn't say.
  var count: Int?

  /// Off the main thread: a library can have thousands of albums.
  @concurrent
  static func grouped(_ albums: [RemoteAlbum], kind: AlbumCollectionKind, count: Int?) async -> AlbumList {
    AlbumList(kind: kind, sections: BrowserFacts.albumSections(albums, kind: kind), count: count)
  }
}

struct AlbumsView: View {
  @EnvironmentObject private var session: AppSession

  @AppStorage("albums-sort") private var kind = AlbumCollectionKind.recentlyAdded
  @State private var shown: AlbumList?
  @State private var errorMessage: String?
  @State private var reloads = 0

  /// What the page reads for: another value reads again.
  private struct Read: Equatable {
    let reloads: Int
    let kind: AlbumCollectionKind
  }

  var body: some View {
    // Coming back, the list is there at once (REQ-LIB-7). Another sort's would be the wrong answer.
    let list = [shown, session.albumList].compactMap { $0 }.first { $0.kind == kind }
    ScrollViewReader { proxy in
      LibraryPage(spacing: 8) { width in
        controls(count: list?.count)
          .padding(.bottom, 4)
          .id("top")
        if let list {
          if list.sections.isEmpty { emptySort.insteadOfList() } else { grid(list, width: width) }
        } else {
          PagePlaceholder(name: "Albums", errorMessage: errorMessage) { reloads += 1 }
            .insteadOfList()
        }
      }
      .onChange(of: kind) { proxy.scrollTo("top", anchor: .top) }
    }
    .navigationTitle("Albums")
    .refreshes(page: nil) { reloads += 1 }
    .task(id: Read(reloads: reloads + session.libraryChanges, kind: kind)) { await load() }
    .afterPlays { if kind == .recentlyPlayed { reloads += 1 } }
    // "Today" is another day now.
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
      if kind == .recentlyAdded || kind == .recentlyPlayed { reloads += 1 }
    }
    .onChange(of: session.albumChanges) {
      if !session.isUpdatingAlbums, kind == .topRated || kind == .favourites { reloads += 1 }
    }
  }

  private func controls(count: Int?) -> some View {
    HStack(spacing: 12) {
      let picker = Picker("Sort By", selection: $kind) {
        ForEach(AlbumCollectionKind.allCases, id: \.self) { Text($0.title) }
      }
      .labelsHidden()
      .fixedSize()
      let countText = Text(count.map { countLabel($0, "album") } ?? " ")
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(CodaInk.secondary)
        .fixedSize()
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          picker.pickerStyle(.segmented)
          Spacer(minLength: 12)
          countText
        }
        HStack(spacing: 12) {
          picker.pickerStyle(.menu)
          Spacer(minLength: 12)
          countText
        }
      }
    }
  }

  private func grid(_ list: AlbumList, width: CGFloat) -> some View {
    let layout = AlbumGridLayout(contentWidth: width)
    return LazyVGrid(
      columns: Array(
        repeating: GridItem(.fixed(layout.cover), spacing: AlbumGridLayout.gap, alignment: .top), count: layout.columns),
      alignment: .leading, spacing: 22
    ) {
      ForEach(list.sections) { section in
        Section {
          ForEach(section.items) { album in
            AlbumTile(album: album, size: layout.cover, detail: AlbumFacts.artistAndYear(album))
          }
        } header: {
          if !section.title.isEmpty {
            BrowserHeading(title: section.title, spoken: list.kind == .topRated ? countLabel(section.title.count, "star") : nil)
          }
        }
      }
    }
  }

  @ViewBuilder
  private var emptySort: some View {
    switch kind {
    case .topRated:
      ContentUnavailableView(
        "No Rated Albums", systemImage: "star", description: Text("Rate an album and it shows up here."))
    case .favourites:
      ContentUnavailableView(
        "No Favourites", systemImage: "heart", description: Text("Click the heart on an album’s page."))
    default:
      EmptyLibraryView()
    }
  }

  /// The first albums at once, and the whole list when the server has sent it: in between, the list shown would
  /// grow under the pointer.
  private func load() async {
    guard let request = session.sessionRequestContext() else { return }
    let kind = kind, changes = session.albumChanges
    errorMessage = nil
    do {
      let albums = try await request.client.allAlbums(kind, firstPage: { first, count in
        guard shown?.kind != kind, session.albumList?.kind != kind else { return }
        let list = await AlbumList.grouped(first, kind: kind, count: count)
        if !Task.isCancelled, session.isCurrent(request) { shown = list }
      })
      let list = await AlbumList.grouped(albums, kind: kind, count: albums.count)
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      session.takeMarks(of: albums, since: changes)
      session.albumList = list
      if shown != list { shown = list }
    } catch {
      guard !Task.isCancelled, session.isCurrent(request) else { return }
      // The first albums alone would pass for the whole list.
      if session.albumList?.kind != kind { shown = nil }
      errorMessage = error.localizedDescription
    }
  }
}

/// Covers of 128 and more that fill the width.
struct AlbumGridLayout: Equatable {
  static let gap: CGFloat = 16
  let columns: Int
  let cover: CGFloat

  init(contentWidth: CGFloat) {
    columns = max(2, Int((contentWidth + Self.gap) / (128 + Self.gap)))
    cover = ((contentWidth - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)).rounded(.down)
  }
}
