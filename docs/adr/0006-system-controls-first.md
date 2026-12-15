# ADR-0006 Use system controls first, and set up the window with SwiftUI only

## Decision

Coda uses the controls, menus and window parts that SwiftUI and AppKit provide. A control of its
own needs a reason why the system's does not fit, and is listed in
[BP-UI-3](../behaviour/ui.md#bp-ui-3-exceptions-to-system-controls).

The window's toolbar, background and appearance are set with SwiftUI modifiers only. No AppKit code
changes a window's style.

## Context

System controls bring keyboard use, VoiceOver, accessibility settings and new macOS looks with
them. Own controls have to rebuild each of these. Window settings made from AppKit compete with the
ones SwiftUI applies when a window changes state, which can leave an opaque band under the toolbar.

## Consequences

- A design that the system's control cannot show is changed, or becomes a listed exception.
- SwiftUI has no setting for automatic window tabs, so the app delegate turns them off.
