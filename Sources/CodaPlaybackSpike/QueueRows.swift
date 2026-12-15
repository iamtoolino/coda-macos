import Foundation

/// A row's tag in the queue list's selection.
enum QueueRowID: Hashable {
  /// An album block's header, by its first song.
  case album(UUID)
  /// A disc heading, by the disc's first song.
  case disc(UUID)
  case song(UUID)

  /// nil for a header.
  var songID: UUID? {
    if case .song(let id) = self { return id }
    return nil
  }
}

struct QueueRow: Identifiable {
  enum Content {
    case album(QueueGroup)
    case disc(QueueDiscSection)
    /// A song of an album block, numbered under its header.
    case song(QueueEntry)
    /// Any other song, with its own cover.
    case looseSong(QueueEntry)
  }

  let id: QueueRowID
  let content: Content
  /// The songs the row stands for.
  let entryIDs: [UUID]
}

/// The queue as list rows, and how the list's selected rows map to songs (BP-QG-2). Headers are rows of their own: a
/// list draws a `Section` header inside its first row, where it can't be clicked or dragged alone. A header stands for
/// its songs and shows selected exactly while all of them are.
struct QueueRows {
  let rows: [QueueRow]
  /// The songs, in queue order.
  let order: [UUID]
  private let headers: [QueueRowID: [UUID]]
  /// The song after these, when they aren't the whole queue.
  private let next: UUID?

  init(_ entries: [QueueEntry]) {
    var rows: [QueueRow] = []
    for group in queueGroups(entries) {
      guard group.isAlbumBlock else {
        rows += group.entries.map { QueueRow(id: .song($0.id), content: .looseSong($0), entryIDs: [$0.id]) }
        continue
      }
      rows.append(QueueRow(id: .album(group.id), content: .album(group), entryIDs: group.entryIDs))
      rows += Self.songRows(of: group)
    }
    self.init(rows: rows, order: entries.map(\.id), next: nil)
  }

  /// Up Next: one run of the queue, without an album's header, which stands above the list.
  init(upNext entries: [QueueEntry], isAlbum: Bool, next: UUID?) {
    let rows =
      if isAlbum, let first = entries.first {
        Self.songRows(of: QueueGroup(id: first.id, entries: entries))
      } else {
        entries.map { QueueRow(id: .song($0.id), content: .looseSong($0), entryIDs: [$0.id]) }
      }
    self.init(rows: rows, order: entries.map(\.id), next: next)
  }

  private static func songRows(of group: QueueGroup) -> [QueueRow] {
    group.discSections.flatMap { disc in
      (group.showsDiscHeadings
        ? [QueueRow(id: .disc(disc.entryIDs[0]), content: .disc(disc), entryIDs: disc.entryIDs)] : [])
        + group.entries[disc.range].map { QueueRow(id: .song($0.id), content: .song($0), entryIDs: [$0.id]) }
    }
  }

  private init(rows: [QueueRow], order: [UUID], next: UUID?) {
    self.rows = rows
    self.order = order
    self.next = next
    headers = Dictionary(
      uniqueKeysWithValues: rows.filter { $0.id.songID == nil }.map { ($0.id, $0.entryIDs) })
  }

  /// The rows that show selected for `songs`: their own, and each header whose songs are all selected.
  func selectionRows(for songs: Set<UUID>) -> Set<QueueRowID> {
    Set(songs.map(QueueRowID.song)).union(headers.filter { $0.value.allSatisfy(songs.contains) }.keys)
  }

  /// The songs a selection from the list stands for; `previous` is what showed selected before. A header picked without
  /// any of its songs brings them all, one ⌘-clicked off takes them along, and a ⇧ range that ends inside an album
  /// keeps the songs it covers.
  /// `clickedSong` is the song under a click: ⌘-clicked off, an album's only song leaves its header behind, which looks
  /// like a click on that header.
  func songs(
    selecting selection: Set<QueueRowID>, previous: Set<QueueRowID>, clickedSong: UUID? = nil
  ) -> Set<UUID> {
    let picked = Set(selection.compactMap(\.songID))
    let newlyPicked = picked.subtracting(previous.compactMap(\.songID))
    var songs = picked
    var dropped = Set<UUID>()
    for (header, own) in headers {
      if selection.contains(header) {
        let isPickedAlone = !own.contains(where: (previous.contains(header) ? picked : newlyPicked).contains)
        let lostItsSong = previous.contains(header) && clickedSong.map(own.contains) == true
        if isPickedAlone, !lostItsSong { songs.formUnion(own) }
      } else if previous.contains(header), own.allSatisfy(picked.contains) {
        dropped.formUnion(own)
      }
    }
    return songs.subtracting(dropped)
  }

  /// The songs the rows stand for, in queue order.
  func entryIDs(for ids: Set<QueueRowID>) -> [UUID] {
    ordered(Set(ids.flatMap { id in id.songID.map { [$0] } ?? headers[id] ?? [] }))
  }

  func ordered(_ songs: Set<UUID>) -> [UUID] {
    order.filter(songs.contains)
  }

  /// The header that `ids` are: the one with exactly their songs, an album's before its disc's.
  func header(standingFor ids: Set<QueueRowID>) -> QueueRow? {
    let songs = entryIDs(for: ids)
    return rows.first { $0.id.songID == nil && ids.contains($0.id) && $0.entryIDs == songs }
  }

  /// A drop at row `offset` goes before the next song from there that isn't being dragged, or the one after these rows; nil
  /// is the queue's end.
  func insertionTarget(atRowOffset offset: Int, dragging: Set<UUID> = []) -> UUID? {
    rows.dropFirst(max(0, offset)).lazy.compactMap(\.id.songID).first { !dragging.contains($0) } ?? next
  }
}

/// Play Next in the queue's menu: the songs to move, never the current one, and the song they go before: the first after
/// the current one that isn't moving (nil: the end).
func queuePlayNext(_ entryIDs: [UUID], order: [UUID], currentIndex: Int) -> (moving: [UUID], before: UUID?) {
  let moving = entryIDs.filter { $0 != order[currentIndex] }
  let moved = Set(moving)
  return (moving, order[(currentIndex + 1)...].first { !moved.contains($0) })
}

/// The queue's songs a drop moves, each once and in queue order: a dragged header and its dragged songs overlap.
func queueDraggedEntryIDs(_ items: [QueueDropItem], order: [UUID]) -> [UUID] {
  let dragged = Set(items.flatMap { item -> [UUID] in
    if case .reorder(let entryIDs) = item { entryIDs } else { [] }
  })
  return order.filter(dragged.contains)
}
