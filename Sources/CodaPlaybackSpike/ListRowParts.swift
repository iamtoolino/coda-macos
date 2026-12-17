import AppKit
import SwiftUI

/// Text in a selected row takes the selection's own ink, never the accent.
struct RowInk {
  let isSelected: Bool

  func callAsFunction(_ style: some ShapeStyle) -> AnyShapeStyle {
    isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(style)
  }
}

/// Marks the current track in every track list: sound waves while playing, none while paused (BP-QG-3).
struct CurrentTrackGlyph: View {
  let isPlaying: Bool

  var body: some View {
    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
  }
}

/// The list row under the pointer. A list hands a double-click or a context menu the whole selection, not the row it
/// hit. Not observed, so hovering redraws nothing.
@MainActor
final class RowPointer<ID: Hashable> {
  var row: ID?

  /// The row a double-click hit, when it is one of `ids`; nil for Return.
  func doubleClicked(in ids: some Collection<ID>) -> ID? {
    guard NSApp.currentEvent?.type != .keyDown, let row, ids.contains(row) else { return nil }
    return row
  }
}

extension View {
  func notesPointer<ID: Hashable>(_ pointer: RowPointer<ID>, _ id: ID) -> some View {
    onHover { isInside in
      if isInside {
        pointer.row = id
      } else if pointer.row == id {
        pointer.row = nil
      }
    }
  }

  /// Space plays or pauses while a list has the keyboard. Its table keeps the key for type-select, so the Playback
  /// menu never sees it. A button in a row that has the keyboard takes the key itself (REQ-PLAT-2).
  func passesSpaceToPlayback() -> some View {
    onKeyPress(.space, phases: .down) { _ in
      guard listHasKeyboard(in: NSApp.keyWindow), let event = NSApp.currentEvent, event.type == .keyDown,
        NSApp.mainMenu?.performKeyEquivalent(with: event) == true
      else { return .ignored }
      return .handled
    }
  }

  /// Esc and a click below the rows clear a list's selection. With none, Esc goes on, as to Now Playing.
  func clearsSelection(isEmpty: Bool, _ clear: @escaping @MainActor () -> Void) -> some View {
    onKeyPress(.escape) {
      guard !isEmpty else { return .ignored }
      clear()
      return .handled
    }
    .onEmptyAreaClick(clear)
  }
}

/// Whether a list itself has the keyboard, not something in one of its rows: SwiftUI gives a list's key handler the keys
/// of both. Its lists are table views.
@MainActor
func listHasKeyboard(in window: NSWindow?) -> Bool { window?.firstResponder is NSTableView }

struct DiscSectionHeading: View {
  let number: Int
  let subtitle: String?
  let durationSeconds: Int
  var compact = false
  var ink = AnyShapeStyle(.secondary)

  var body: some View {
    HStack(spacing: compact ? 6 : 8) {
      Text("Disc \(number)")
        .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
        .textCase(.uppercase)

      if let subtitle, !subtitle.isEmpty {
        Text(subtitle)
          .font(compact ? .caption2 : .caption)
          .lineLimit(1)
      }

      Spacer(minLength: 8)

      if durationSeconds > 0 {
        Text(formatCollectionDuration(durationSeconds))
          .font((compact ? Font.caption2 : Font.caption).monospacedDigit())
      }
    }
    .foregroundStyle(ink)
    .accessibilityElement(children: .combine)
  }
}

/// The speaker before the name of what is playing.
struct PlayingTitle: View {
  @Environment(ThemeModel.self) private var theme
  let title: String
  /// Nil when it isn't the one playing.
  let isPlaying: Bool?
  let size: CGFloat
  var weight: Font.Weight = .regular
  var ink = CodaInk.primary
  var isSelected = false

  var body: some View {
    let rowInk = RowInk(isSelected: isSelected)
    HStack(spacing: 5) {
      if let isPlaying {
        CurrentTrackGlyph(isPlaying: isPlaying)
          .font(.system(size: 11))
          .foregroundStyle(rowInk(theme.page.fill))
      }
      Text(title)
        .font(.system(size: size, weight: weight))
        .foregroundStyle(rowInk(ink))
        .lineLimit(1)
    }
  }
}

/// A song with its cover, artist and album.
struct SongRow: View {
  @Environment(ThemeModel.self) private var theme
  let song: RemoteSong
  let coverURL: URL?
  let height: CGFloat
  let coverSize: CGFloat
  var isSelected = false
  /// The song is what was searched for.
  var isMatch = false
  /// Nil when another song is the current one.
  let isPlaying: Bool?
  let play: () -> Void
  @State private var showsPlay = false

  var body: some View {
    let ink = RowInk(isSelected: isSelected)
    HStack(spacing: 12) {
      ArtworkImage(url: coverURL, size: coverSize)
        .overlay {
          if showsPlay { SmallCoverPlayButton(coverSize: coverSize, help: "Play from \(song.title)", action: play) }
        }
      VStack(alignment: .leading, spacing: 2) {
        PlayingTitle(
          title: song.title, isPlaying: isPlaying, size: 15,
          ink: isPlaying != nil || isMatch ? theme.page.text : CodaInk.primary, isSelected: isSelected)
        Text([song.artistName, song.albumName].compactMap(\.nonEmpty).joined(separator: " · "))
          .font(.system(size: 12))
          .foregroundStyle(ink(CodaInk.secondary))
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      Text(formatDuration(song.duration ?? 0))
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(ink(CodaInk.secondary))
    }
    .fadesWithTheme(theme.page)
    .frame(height: height)
    .contentShape(Rectangle())
    .onPointerRest { showsPlay = $0 }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      [song.title, song.artistName, song.albumName, spokenDuration(song.duration ?? 0)].compactMap(\.nonEmpty)
        .joined(separator: ", "))
    .accessibilityValue(rowAccessibilityValue(isPlaying: isPlaying, isMatch: isMatch))
  }
}

/// What a row shows by its colour and marks alone.
func rowAccessibilityValue(isPlaying: Bool?, isMatch: Bool) -> String {
  [isPlaying.map { CoverChip.playing($0).accessibilityValue }, isMatch ? "Exact match" : nil]
    .compactMap { $0 }.joined(separator: ", ")
}
