import SwiftUI

/// An album run's header on a playlist.
struct TrackListAlbumLabel: View {
  let artworkURL: URL?
  let title: String
  let artist: String
  let detail: String

  var body: some View {
    HStack(spacing: 12) {
      ArtworkImage(url: artworkURL)
        // Headers match standalone rows of the same list: same cover size, two lines.
        .frame(width: 44, height: 44)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.headline)
          .lineLimit(1)
        Text([artist, detail].filter { !$0.isEmpty }.joined(separator: " · "))
          .font(Font.subheadline.monospacedDigit())
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Spacer()
    }
  }
}
