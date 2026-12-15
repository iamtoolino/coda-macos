import AppKit
import Foundation

struct TrackSelectionModifiers: OptionSet {
  let rawValue: Int

  static let shift = Self(rawValue: 1 << 0)
  static let command = Self(rawValue: 1 << 1)
}

struct OrderedQueueSelection<ID: Hashable> {
  let ids: [ID]
  let anchorIDs: [ID]
}

func queueSelectionContainsAll<ID: Hashable>(
  _ selected: [ID],
  collection: [ID]
) -> Bool {
  guard !collection.isEmpty else { return false }
  let selectedSet = Set(selected)
  return collection.allSatisfy(selectedSet.contains)
}

func updatedQueueSelection<ID: Hashable>(
  current: [ID],
  anchorIDs: [ID],
  clickedIDs: [ID],
  ordered: [ID],
  modifiers: TrackSelectionModifiers
) -> OrderedQueueSelection<ID> {
  let clickedSet = Set(clickedIDs)
  let orderedClicked = ordered.filter(clickedSet.contains)
  guard !orderedClicked.isEmpty else {
    return OrderedQueueSelection(ids: current, anchorIDs: anchorIDs)
  }

  if modifiers.contains(.shift) {
    let indexByID = Dictionary(
      ordered.enumerated().map { ($1, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    let anchorIndices = anchorIDs.compactMap { indexByID[$0] }
    let clickedIndices = orderedClicked.compactMap { indexByID[$0] }
    if let anchorStart = anchorIndices.min(), let anchorEnd = anchorIndices.max(),
      let clickedStart = clickedIndices.min(), let clickedEnd = clickedIndices.max()
    {
      let bounds = min(anchorStart, clickedStart)...max(anchorEnd, clickedEnd)
      let range = Set(ordered[bounds])
      let selected = modifiers.contains(.command)
        ? Set(current).union(range)
        : range
      return OrderedQueueSelection(
        ids: ordered.filter(selected.contains),
        anchorIDs: anchorIDs
      )
    }
  }

  if modifiers.contains(.command) {
    var selected = Set(current)
    if queueSelectionContainsAll(current, collection: orderedClicked) {
      selected.subtract(orderedClicked)
    } else {
      selected.formUnion(orderedClicked)
    }
    return OrderedQueueSelection(
      ids: ordered.filter(selected.contains),
      anchorIDs: orderedClicked
    )
  }

  return OrderedQueueSelection(ids: orderedClicked, anchorIDs: orderedClicked)
}

@MainActor
func currentTrackSelectionModifiers() -> TrackSelectionModifiers {
  let eventModifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
  var modifiers: TrackSelectionModifiers = []
  if eventModifiers.contains(.shift) {
    modifiers.insert(.shift)
  }
  if eventModifiers.contains(.command) {
    modifiers.insert(.command)
  }
  return modifiers
}
