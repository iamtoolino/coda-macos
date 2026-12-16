import SwiftUI

/// Edit ▸ Remove from Queue (⌫): set while the queue has the keyboard and a selection.
struct QueueRemoval {
  let perform: @MainActor () -> Void
}

extension FocusedValues {
  @Entry var queueRemoval: QueueRemoval?
}

struct QueueEditCommands: Commands {
  @FocusedValue(\.queueRemoval) private var removal

  var body: some Commands {
    CommandGroup(after: .pasteboard) {
      Divider()
      Button("Remove from Queue") { removal?.perform() }
        .keyboardShortcut(.delete, modifiers: [])
        .disabled(removal == nil)
    }
  }
}

/// The queue as a system list (BP-QG-2): the system draws selection, insertion line and scroll bars.
struct QueueList: View {
  @Environment(LibraryNavigation.self) private var navigation
  @Environment(QueueColumn.self) private var queueColumn
  @Environment(ThemeModel.self) private var theme
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  /// Now Playing's Up Next lists only this run, in larger rows; nil in the queue column.
  var upNext: UpNextRun?
  /// The run's album, once known.
  var album: RemoteAlbum?
  @State private var queueRows = QueueRows([])
  @State private var rowsRevision: Int?
  /// The albums of the queue's blocks, once known: the year, and whether songs name their artist.
  @State private var albums: [String: RemoteAlbum] = [:]
  @State private var selectedSongs: Set<UUID> = []
  /// What the list itself reported, for the one turn before the whole selection is given back (`selection`).
  @State private var reportedRows: Set<QueueRowID>?
  @State private var lastDrop: Task<Void, Never>?
  @State private var pointer = RowPointer<QueueRowID>()

  private var rows: QueueRows { upNext?.rows ?? queueRows }

  var body: some View {
    ScrollViewReader { proxy in
      Group {
        if player.queue.isEmpty {
          ContentUnavailableView(
            "Queue Is Empty", systemImage: "music.note.list", description: Text("Drag albums, songs or artists here")
          )
          .frame(maxHeight: .infinity)
          .dropDestination(for: QueueDropItem.self) { items, _ in
            drop(items, dragged: [], before: nil)
          }
        } else {
          list
            .onAppear {
              refreshRows()
              reveal(proxy)
            }
        }
      }
      .onChange(of: player.queueRevision) { refreshRows() }
      .onChange(of: player.queueReplacements) {
        clearSelection()
        reveal(proxy)
      }
      // A hidden column keeps its list, so showing it again is no appearance.
      .onChange(of: queueColumn.isShown) { if queueColumn.isShown { reveal(proxy) } }
      .onChange(of: queueColumn.currentSongRequest) { reveal(proxy, animated: true) }
      // Up Next has no other place to find what plays.
      .onChange(of: player.currentEntry?.id) {
        guard upNext != nil else { return }
        selectedSongs.formIntersection(rows.order)
        // Selected songs are being worked with: the list stays.
        if selectedSongs.isEmpty { reveal(proxy) }
      }
    }
  }

  private var list: some View {
    List(selection: selection) {
      ForEach(rows.rows) { row in
        rowView(row)
          // The list drags every selected row, so each carries only its own songs.
          .draggable(QueueDropItem.reorder(row.entryIDs))
          .dragConfiguration(.codaInternal(allowMove: true))
          .tag(row.id)
      }
      .dropDestination(for: QueueDropItem.self) { items, offset in
        let dragged = queueDraggedEntryIDs(items, order: rows.order)
        drop(items, dragged: dragged, before: rows.insertionTarget(atRowOffset: offset, dragging: Set(dragged)))
      }
    }
    // Rounded selection, no separators and small rows; its own background goes, so the column's surface shows.
    .listStyle(.sidebar)
    .environment(\.sidebarRowSize, .small)
    .scrollContentBackground(.hidden)
    .scrollBounceBehavior(upNext == nil ? .automatic : .basedOnSize)
    .contextMenu(forSelectionType: QueueRowID.self) { ids in
      menu(for: ids)
    } primaryAction: { ids in
      primaryAction(ids)
    }
    // ⌫ is the Edit menu's; a menu item has one shortcut.
    .onKeyPress(.deleteForward) {
      guard !selectedSongs.isEmpty else { return .ignored }
      remove(rows.ordered(selectedSongs))
      return .handled
    }
    .passesSpaceToPlayback()
    .clearsSelection(isEmpty: selectedSongs.isEmpty, clearSelection)
    .focusedValue(\.queueRemoval, selectedSongs.isEmpty ? nil : QueueRemoval { remove(rows.ordered(selectedSongs)) })
  }

  @ViewBuilder
  private func rowView(_ row: QueueRow) -> some View {
    let ink = RowInk(isSelected: row.entryIDs.allSatisfy(selectedSongs.contains))
    switch row.content {
    case .album(let group):
      QueueAlbumHeaderRow(group: group, album: group.albumID.flatMap { albums[$0] }, ink: ink)
        .task(id: group.albumID) {
          guard let id = group.albumID, let album = await session.albumMetadata(id: id) else { return }
          // Only news redraws the list, not each header that scrolls into view.
          if albums[id] != album { albums[id] = album }
        }
    case .disc(let disc):
      DiscSectionHeading(
        number: disc.number, subtitle: disc.subtitle, durationSeconds: disc.durationSeconds, compact: true,
        ink: ink(CodaInk.secondary)
      )
      .padding(.top, 4)
    case .song(let entry):
      QueueSongRow(
        entry: entry, namesArtist: namesArtist(entry), marker: marker(for: entry), ink: ink, isLarge: upNext != nil
      )
      .notesPointer(pointer, row.id)
      .accessibilityAction(named: "Play") { play(entry.id) }
    case .looseSong(let entry):
      QueueLooseSongRow(entry: entry, marker: marker(for: entry), ink: ink, isLarge: upNext != nil)
        .notesPointer(pointer, row.id)
        .accessibilityAction(named: "Play") { play(entry.id) }
    }
  }

  private func marker(for entry: QueueEntry) -> QueuePlayingMarker? {
    guard entry.id == player.currentEntry?.id else { return nil }
    return QueuePlayingMarker(isPlaying: player.isPlaying, accent: theme.window)
  }

  private func namesArtist(_ entry: QueueEntry) -> Bool {
    (album ?? entry.albumID.flatMap { albums[$0] })?.isCompilation ?? entry.isCompilation ?? false
  }

  // MARK: Selection

  /// What the list reports is made whole (a header clicked alone brings its songs) and given back one turn later: given
  /// back at once, the list sees no change after a second click on a header and leaves the header selected alone.
  private var selection: Binding<Set<QueueRowID>> {
    Binding(
      get: { reportedRows ?? rows.selectionRows(for: selectedSongs) },
      set: { ids in
        selectedSongs = rows.songs(
          selecting: ids, previous: reportedRows ?? rows.selectionRows(for: selectedSongs),
          clickedSong: NSApp.currentEvent?.type == .keyDown ? nil : pointer.row?.songID)
        guard rows.selectionRows(for: selectedSongs) != ids else {
          reportedRows = nil
          return
        }
        reportedRows = ids
        DispatchQueue.main.async {
          if reportedRows == ids { reportedRows = nil }
        }
      })
  }

  private func clearSelection() {
    reportedRows = nil
    selectedSongs = []
  }

  /// Return plays the one selected song, a double-click the song it hit. Headers never play.
  private func primaryAction(_ ids: Set<QueueRowID>) {
    let songs = rows.entryIDs(for: ids)
    if case .song(let hit) = pointer.doubleClicked(in: songs.map(QueueRowID.song)) {
      selectedSongs = [hit]
      play(hit)
    } else if songs.count == 1, NSApp.currentEvent?.type == .keyDown || ids == [.song(songs[0])] {
      // Also a double-click on a song the pointer hadn't reported yet, as in an inactive window.
      play(songs[0])
    }
  }

  // MARK: Queue

  private func refreshRows() {
    guard rowsRevision != player.queueRevision else { return }
    rowsRevision = player.queueRevision
    if upNext == nil { queueRows = QueueRows(player.queue) }
    selectedSongs.formIntersection(rows.order)
  }

  private func play(_ entryID: UUID) {
    guard let index = player.queueEntryIDs.firstIndex(of: entryID) else { return }
    player.play(index: index)
  }

  private func remove(_ entryIDs: [UUID]) {
    player.remove(entryIDs: entryIDs)
  }

  private func drop(_ items: [QueueDropItem], dragged: [UUID], before target: UUID?) {
    guard dragged.isEmpty else {
      player.move(entryIDs: dragged, before: target)
      return
    }
    let library = libraryDropItems(items)
    // One after the other: an album that loads slowly must not end up inside the next drop.
    let previous = lastDrop
    lastDrop = Task {
      await previous?.value
      await session.insert(libraryItems: library, before: target, into: player)
    }
  }

  /// The current song to the middle: when the list appears, with another queue and on ⌘L, and in Up Next with another
  /// song.
  private func reveal(_ proxy: ScrollViewProxy, animated: Bool = false) {
    Task { @MainActor in
      // New rows lay out first, and a new queue says which song is current after its rows.
      await Task.yield()
      guard let current = player.currentEntry?.id else { return }
      withAnimation(animated ? .default : nil) { proxy.scrollTo(QueueRowID.song(current), anchor: .center) }
    }
  }

  // MARK: Menus

  /// A header's own menu when the click was on it; else the songs'.
  @ViewBuilder
  private func menu(for ids: Set<QueueRowID>) -> some View {
    let songs = rows.entryIDs(for: ids)
    let header = pointer.row == nil ? rows.header(standingFor: ids) : nil
    if case .album(let group) = header?.content {
      Button("Play Album Now", systemImage: "play") { play(group.entryIDs[0]) }
      showButtons(albumID: group.albumID, artistID: albumArtist(of: group)?.id)
      Divider()
      Button("Remove Album from Queue", systemImage: "trash", role: .destructive) { remove(songs) }
    } else if header != nil {
      Button("Remove Disc from Queue", systemImage: "trash", role: .destructive) { remove(songs) }
    } else if let first = player.queue.first(where: { $0.id == songs.first }) {
      let picked = Set(songs)
      let entries = player.queue.filter { picked.contains($0.id) }
      let albumID = entries.shared { AlbumSequenceResolver.normalizedAlbumID($0.albumID) }
      let artistID = entries.shared { $0.artistCredit.artists.first?.id }
      Button("Play Now", systemImage: "play") { play(first.id) }
      Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(entryIDs: songs) }
        .disabled(player.currentEntry == nil || songs == [player.currentEntry?.id])
      if albumID != nil || artistID != nil { Divider() }
      showButtons(albumID: albumID, artistID: artistID)
      Divider()
      Button("Remove from Queue", systemImage: "trash", role: .destructive) { remove(songs) }
        .keyboardShortcut(.delete, modifiers: [])
    }
  }

  @ViewBuilder
  private func showButtons(albumID: String?, artistID: String?) -> some View {
    if let albumID {
      Button("Show Album", systemImage: "square.stack") { navigation.open(.album(albumID)) }
    }
    if let artistID {
      Button("Show Artist", systemImage: "person") { navigation.open(.artist(artistID)) }
    }
  }

  private func albumArtist(of group: QueueGroup) -> RemoteArtistReference? {
    group.albumID.flatMap { albums[$0]?.artistCredit.artists.first } ?? group.entries[0].albumArtists.first
  }
}

// MARK: Rows

/// The current song's mark: the glyph in the number's place and the title in the accent (BP-QG-3).
private struct QueuePlayingMarker {
  let isPlaying: Bool
  let accent: AccentTheme

  var accessibilityValue: String { CoverChip.playing(isPlaying).accessibilityValue }
}

private struct QueueAlbumHeaderRow: View {
  let group: QueueGroup
  let album: RemoteAlbum?
  let ink: RowInk

  var body: some View {
    HStack(spacing: 10) {
      ArtworkImage(url: group.entries[0].cover?.thumbnailURL, size: 44)
      VStack(alignment: .leading, spacing: 2) {
        Text(group.albumTitle)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(ink(CodaInk.primary))
        Text([album?.artistName.nonEmpty ?? group.artist, group.detail(album: album)].joined(separator: " · "))
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(ink(CodaInk.secondary))
      }
      .lineLimit(1)
    }
    .padding(.top, 8)
    .padding(.bottom, 2)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(group.albumTitle), \(album?.artistName.nonEmpty ?? group.artist)")
  }
}

/// Number, title and length; a compilation's song also names its artist.
private struct QueueSongRow: View {
  let entry: QueueEntry
  let namesArtist: Bool
  let marker: QueuePlayingMarker?
  let ink: RowInk
  let isLarge: Bool

  var body: some View {
    HStack(spacing: isLarge ? 10 : 8) {
      Group {
        if let marker {
          CurrentTrackGlyph(isPlaying: marker.isPlaying).foregroundStyle(ink(marker.accent.fill))
        } else {
          Text(entry.trackNumber.map(String.init) ?? "–").foregroundStyle(ink(CodaInk.tertiary))
        }
      }
      .font(.system(size: isLarge ? 12 : 11).monospacedDigit())
      .frame(width: 20, alignment: .trailing)
      VStack(alignment: .leading, spacing: 0) {
        Text(entry.title).foregroundStyle(ink(marker?.accent.text ?? CodaInk.primary))
        if namesArtist {
          Text(entry.artist)
            .font(.system(size: isLarge ? 12 : 11))
            .foregroundStyle(ink(CodaInk.secondary))
        }
      }
      .lineLimit(1)
      QueueRowLength(entry: entry, ink: ink, isLarge: isLarge)
    }
    .frame(height: isLarge ? 28 : nil)
    .modifier(QueueSongRowStyle(entry: entry, marker: marker, isLarge: isLarge))
  }
}

/// A song outside album blocks. The mark stands before the title, because the cover is too small for one.
private struct QueueLooseSongRow: View {
  let entry: QueueEntry
  let marker: QueuePlayingMarker?
  let ink: RowInk
  let isLarge: Bool

  var body: some View {
    let coverSize: CGFloat = isLarge ? 32 : 30
    HStack(spacing: isLarge ? 10 : 8) {
      ArtworkImage(url: entry.cover?.thumbnailURL, size: coverSize)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 4) {
          if let marker {
            CurrentTrackGlyph(isPlaying: marker.isPlaying)
              .font(.system(size: 11))
              .foregroundStyle(ink(marker.accent.fill))
          }
          Text(entry.title).foregroundStyle(ink(marker?.accent.text ?? CodaInk.primary))
        }
        Text([entry.artist, entry.album].compactMap(\.nonEmpty).joined(separator: " · "))
          .font(.system(size: isLarge ? 12 : 11))
          .foregroundStyle(ink(CodaInk.secondary))
      }
      .lineLimit(1)
      QueueRowLength(entry: entry, ink: ink, isLarge: isLarge)
    }
    .padding(.vertical, isLarge ? 4 : 2)
    .modifier(QueueSongRowStyle(entry: entry, marker: marker, isLarge: isLarge))
  }
}

private struct QueueRowLength: View {
  let entry: QueueEntry
  let ink: RowInk
  let isLarge: Bool

  var body: some View {
    Spacer(minLength: 4)
    Text(formatDuration(entry.durationSeconds))
      .font(.system(size: isLarge ? 12 : 11).monospacedDigit())
      .foregroundStyle(ink(CodaInk.tertiary))
  }
}

private struct QueueSongRowStyle: ViewModifier {
  let entry: QueueEntry
  let marker: QueuePlayingMarker?
  let isLarge: Bool

  func body(content: Content) -> some View {
    content
      .font(.system(size: isLarge ? 15 : 13))
      .fadesWithTheme(marker?.accent)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(entry.title), \(entry.artist), \(spokenDuration(entry.durationSeconds))")
      .accessibilityValue(marker?.accessibilityValue ?? "")
  }
}
