import SwiftUI

/// Play Next and Add to Queue, the same in every menu.
struct QueueAddItems: View {
  let playNext: () -> Void
  let addToQueue: () -> Void

  var body: some View {
    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward", action: playNext)
    Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward", action: addToQueue)
  }
}

extension AppSession {
  /// The switch of every heart and menu (REQ-LIB-10). Off without an album.
  func favourite(_ album: RemoteAlbum?) -> Binding<Bool> {
    Binding(
      get: { album.map(self.isFavourite) ?? false },
      set: { isFavourite in
        guard let album else { return }
        Task { await self.setFavourite(isFavourite, album: album) }
      })
  }
}

/// The album menu's items (BP-UI-5).
struct AlbumMenuItems: View {
  @EnvironmentObject private var session: AppSession
  @Environment(LibraryNavigation.self) private var navigation
  let album: RemoteAlbum
  /// The album page has the stars and the heart in sight.
  var showsMarks = true
  /// The artist whose page this is on: the menu doesn't lead there.
  var pageArtistID: String?
  let play: () -> Void
  let playNext: () -> Void
  let addToQueue: () -> Void

  var body: some View {
    Button("Play", systemImage: "play", action: play)
    QueueAddItems(playNext: playNext, addToQueue: addToQueue)
    if showsMarks {
      Divider()
      ratingMenu
      Toggle("Favourite", isOn: session.favourite(album))
    }
    if let artist = album.artistCredit.artists.first, artist.id != pageArtistID {
      Divider()
      Button("Show Artist", systemImage: "person") { navigation.open(.artist(artist.id)) }
    }
  }

  private var ratingMenu: some View {
    Picker(
      "Rating",
      selection: Binding(
        get: { session.rating(for: album) ?? 0 },
        set: { rating in
          Task { await session.updateAlbumRating(rating, forAlbumID: album.id, fallback: album.userRating) }
        })
    ) {
      ForEach((1...5).reversed(), id: \.self) { stars in
        Text(String(repeating: "★", count: stars)).tag(stars).accessibilityLabel("\(stars) of 5 stars")
      }
      Divider()
      Text("None").tag(0)
    }
    .pickerStyle(.menu)
    .disabled(session.isUpdatingAlbumRating)
  }
}

/// The menu of an album in a list, whose songs are read when they are needed.
struct AlbumContextMenu: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController
  let album: RemoteAlbum
  var pageArtistID: String?

  var body: some View {
    AlbumMenuItems(
      album: album, pageArtistID: pageArtistID,
      play: { perform(.play) }, playNext: { perform(.playNext) }, addToQueue: { perform(.addToQueue) })
  }

  private func perform(_ action: QueueAction) { session.perform(action, albums: [album], in: player) }
}

struct PlaylistMenuItems: View {
  let perform: (QueueAction) -> Void

  var body: some View {
    Button("Play", systemImage: "play") { perform(.play) }
    QueueAddItems(playNext: { perform(.playNext) }, addToQueue: { perform(.addToQueue) })
  }
}

/// The menu of one or more songs (BP-UI-5).
struct SongMenuItems: View {
  @Environment(LibraryNavigation.self) private var navigation
  let songs: [RemoteSong]
  let showsAlbum: Bool
  let play: () -> Void
  let playNext: () -> Void
  let addToQueue: () -> Void

  var body: some View {
    if !songs.isEmpty {
      Button("Play", systemImage: "play", action: play)
      QueueAddItems(playNext: playNext, addToQueue: addToQueue)
      let albumID = showsAlbum ? songs.shared { $0.albumId?.nonEmpty } : nil
      let artistID = songs.shared { $0.artistCredit.artists.first?.id }
      if albumID != nil || artistID != nil { Divider() }
      if let albumID {
        Button("Show Album", systemImage: "square.stack") { navigation.open(.album(albumID)) }
      }
      if let artistID {
        Button("Show Artist", systemImage: "person") { navigation.open(.artist(artistID)) }
      }
    }
  }
}

extension Array {
  /// What all songs of a selection have in common.
  func shared(_ value: (Element) -> String?) -> String? {
    guard let first = first.flatMap(value), allSatisfy({ value($0) == first }) else { return nil }
    return first
  }
}
