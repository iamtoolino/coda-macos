import AppKit
import SwiftUI

extension View {
  /// Clears a list's selection on a click below its rows, as in the Finder (BP-UI-3).
  func onEmptyAreaClick(_ clear: @escaping @MainActor () -> Void) -> some View {
    background(EmptyAreaClickMonitor(clear: clear))
  }
}

/// A plain left click on no row; ⌘ and ⇧ extend a selection and ⌃ opens the menu.
func clickClearsSelection(rowUnderPointer: Int, modifiers: NSEvent.ModifierFlags) -> Bool {
  rowUnderPointer < 0 && modifiers.isDisjoint(with: [.command, .shift, .control])
}

/// An event monitor, because SwiftUI gives a list no click below its rows. The event always goes on.
private struct EmptyAreaClickMonitor: NSViewRepresentable {
  let clear: @MainActor () -> Void

  func makeNSView(context: Context) -> MonitorView { MonitorView() }

  func updateNSView(_ view: MonitorView, context: Context) { view.clear = clear }

  final class MonitorView: NSView {
    var clear: (@MainActor () -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
        self?.handle(event)
        return event
      }
    }

    private func handle(_ event: NSEvent) {
      guard let window, event.window === window, !isHiddenOrHasHiddenAncestor,
        bounds.contains(convert(event.locationInWindow, from: nil)),
        let table = table(at: event.locationInWindow, in: window)
      else { return }
      let row = table.row(at: table.convert(event.locationInWindow, from: nil))
      if clickClearsSelection(rowUnderPointer: row, modifiers: event.modifierFlags) { clear?() }
    }

    /// The table under the pointer, also through the clip view below its last row; never under a scroller.
    private func table(at location: NSPoint, in window: NSWindow) -> NSTableView? {
      guard let content = window.contentView else { return nil }
      var view = content.hitTest(content.convert(location, from: nil))
      while let candidate = view, !(candidate is NSScroller) {
        if let table = candidate as? NSTableView { return table }
        if let clip = candidate as? NSClipView { return clip.documentView as? NSTableView }
        view = candidate.superview
      }
      return nil
    }
  }
}
