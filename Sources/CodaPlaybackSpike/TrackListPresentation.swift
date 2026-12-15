import Foundation

struct QueueDiscSection {
  let range: Range<Int>
  let number: Int
  let subtitle: String?
  let durationSeconds: Int
  let entryIDs: [UUID]
}

struct QueueGroup: Identifiable {
  let id: UUID
  let entries: [QueueEntry]
  let entryIDs: [UUID]
  let showsDiscHeadings: Bool
  let discSections: [QueueDiscSection]
  private let durationSeconds: Int

  init(id: UUID, entries: [QueueEntry]) {
    self.id = id
    self.entries = entries
    entryIDs = entries.map(\.id)
    durationSeconds = entries.reduce(0) { $0 + $1.durationSeconds }
    var sections: [QueueDiscSection] = []
    var start = 0
    while start < entries.count {
      let number = max(1, entries[start].discNumber ?? 1)
      var end = start + 1
      while end < entries.count, max(1, entries[end].discNumber ?? 1) == number { end += 1 }
      let slice = entries[start..<end]
      sections.append(QueueDiscSection(
        range: start..<end, number: number,
        subtitle: slice.first { $0.discSubtitle?.nonEmpty != nil }?.discSubtitle,
        durationSeconds: slice.reduce(0) { $0 + $1.durationSeconds },
        entryIDs: slice.map(\.id)
      ))
      start = end
    }
    discSections = sections
    showsDiscHeadings = Set(sections.map(\.number)).count > 1
      || sections.contains { $0.subtitle != nil }
  }

  /// The column shows a run as an album from three songs on; ReplayGain and album resume count from two (BP-QG-1).
  var isAlbumBlock: Bool { albumID != nil && entries.count >= 3 }
  var albumID: String? { AlbumSequenceResolver.normalizedAlbumID(entries.first?.albumID) }
  var albumTitle: String { entries.first?.album.nonEmpty ?? "Unknown Album" }
  var artist: String { entries.first?.albumArtistName.nonEmpty ?? "Unknown Artist" }

  func detail(album: RemoteAlbum?) -> String {
    albumGroupDetail(album: album, durationSeconds: durationSeconds)
  }
}

struct IndexedSong: Identifiable {
  let index: Int
  let song: RemoteSong
  var id: String { "\(index):\(song.id)" }
}

struct PlaylistGroup: Identifiable {
  let id: Int
  let songs: [IndexedSong]
  var isStandalone: Bool { songs.count == 1 }
  var albumID: String? { AlbumSequenceResolver.normalizedAlbumID(songs.first?.song.albumId) }

  var albumTitle: String { songs.first?.song.albumName.nonEmpty ?? "Unknown Album" }
  var artist: String { songs.first?.song.albumArtistName.nonEmpty ?? "Unknown Artist" }
  func detail(album: RemoteAlbum?) -> String {
    albumGroupDetail(album: album,
                     durationSeconds: songs.compactMap { $0.song.duration }.reduce(0, +))
  }
}

func queueGroups(_ entries: [QueueEntry]) -> [QueueGroup] {
  AlbumSequenceResolver.groups(albumIDs: entries.map(\.albumID)).map { group in
    QueueGroup(id: entries[group.range.lowerBound].id, entries: Array(entries[group.range]))
  }
}

func playlistGroups(_ songs: [RemoteSong]) -> [PlaylistGroup] {
  AlbumSequenceResolver.groups(albumIDs: songs.map(\.albumId)).map { group in
    PlaylistGroup(id: group.range.lowerBound,
                  songs: group.range.map { IndexedSong(index: $0, song: songs[$0]) })
  }
}

/// The year is the album's own, so none shows until the album's data is known: a song's year can differ (BP-QG-3).
private func albumGroupDetail(album: RemoteAlbum?, durationSeconds: Int) -> String {
  [album?.releaseYear.map(String.init), formatCollectionDuration(durationSeconds).nonEmpty]
    .compactMap { $0 }.joined(separator: " · ")
}
