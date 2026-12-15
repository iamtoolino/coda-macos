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
  /// menu never sees it.
  func passesSpaceToPlayback() -> some View {
    onKeyPress(.space, phases: .down) { _ in
      guard let event = NSApp.currentEvent, event.type == .keyDown,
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
