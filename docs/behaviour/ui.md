# Interface behaviour

These rules hold on every page. Sizes and layouts live in the code.

## BP-UI-1 Closing Now Playing

- Now Playing closes through its cover, Esc, Back, ⌘E or a step in the library. A click beside its
  content does nothing.
- Back closes Now Playing first and leaves the page beneath it as it was.
- A step in the library changes the page beneath Now Playing without motion. Now Playing then fades
  out over the new page.

## BP-UI-2 Motion between pages

- The old page goes at once. The new one fades in and moves a short way into place.
- Opened pages and Forward arrive from the right, Back from the left. Sections follow the toolbar's
  order: Home, Artists, Albums, Search.
- Steps in quick succession, such as a held key, show their page without motion.
- With Reduce Motion, pages only fade.
- The toolbar, the playback controls and the queue stay still.

## BP-UI-3 Exceptions to system controls

Coda uses the system's controls ([ADR-0006](../adr/0006-system-controls-first.md)). Each exception
is listed here, with its reason also beside the code.

| Element | Reason |
| --- | --- |
| Event monitor for a click below a list's rows | SwiftUI gives a list no such click, and it clears the selection as in the Finder |
| Tracking the list row under the pointer | a list hands a double-click its whole selection, not the row it hit |
| Passing Space from a list to the Playback menu | a list keeps the key for finding a row by typing |
| Seek bar and volume panel | they share one floating row of playback controls |
| Backdrop drawn with Core Animation | the system has no background made from a cover, and SwiftUI would blur it again on every step of a resize |
| Event monitor for the mouse's side buttons and the trackpad swipe | SwiftUI has no Back or Forward gesture |
| Event monitor for input before Now Playing opens by itself | macOS does not report idle time inside a window |
| Window occlusion observer | SwiftUI does not report a fully covered window |
