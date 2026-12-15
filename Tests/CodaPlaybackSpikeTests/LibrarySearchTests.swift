import Testing

@testable import CodaPlaybackSpike

@Suite("Library search")
struct LibrarySearchTests {
  private func artist(_ name: String) -> RemoteArtist { RemoteArtist(id: name, name: name) }
  private func album(_ name: String) -> RemoteAlbum { RemoteAlbum(id: name, name: name) }
  private func song(_ title: String, album: String? = nil) -> RemoteSong {
    RemoteSong(id: title, title: title, albumId: album)
  }

  @Test("REQ-LIB-8: Return opens an exact artist, an exact album, then the first artist, album or song's album")
  func topResult() {
    func top(_ artists: [String], _ albums: [String], _ songs: [RemoteSong] = []) -> LibraryRoute? {
      SearchFacts.topResult(
        LibrarySearchResults(artists: artists.map(artist), albums: albums.map(album), songs: songs), query: "Épica")
    }
    #expect(top(["Other", "Epica"], ["epica"]) == .artist("Epica"))
    #expect(top(["Other"], ["First", "EPICA"]) == .album("EPICA"))
    #expect(top(["Other"], ["First"]) == .artist("Other"))
    #expect(top([], ["First"]) == .album("First"))
    #expect(top([], [], [song("Loose"), song("Song", album: "its album")]) == .album("its album"))
    #expect(top([], [], [song("Loose")]) == nil)
  }

  @Test("REQ-LIB-8: one letter finds artists with a word that starts with it, names first")
  func oneLetter() {
    let artists = ["The Sine Wave", "Élan", "Solace", "Bass"].map(artist)
    #expect(SearchFacts.artists(artists, withLetter: "s", limit: 24).map(\.name) == ["Solace", "The Sine Wave"])
    #expect(SearchFacts.artists(artists, withLetter: "e", limit: 24).map(\.name) == ["Élan"])
    #expect(SearchFacts.isTooShortForServer("e"))
    #expect(!SearchFacts.isTooShortForServer("雨"))
  }

  @Test("REQ-LIB-8: the next page adds what is new, and nothing twice")
  func addingPages() {
    let first = LibrarySearchResults(artists: [], albums: [album("a"), album("b")], songs: [])
    let longer = first.adding(LibrarySearchResults(artists: [], albums: [album("b"), album("c")], songs: []))
    #expect(longer.albums.map(\.id) == ["a", "b", "c"])
    #expect(longer.adding(first) == longer)
  }

  @MainActor
  @Test("REQ-LIB-8: spaces alone are no search")
  func spaces() {
    let search = LibrarySearch()
    search.query = "  "
    #expect(search.text.isEmpty)
    search.query = " a "
    #expect(search.text == "a")
  }
}
