# Coda requirements

Coda is a native macOS client for Navidrome and compatible OpenSubsonic servers. It is album-first,
artwork-led and built for listening on a desktop Mac, usually on the same network as the server.

Each requirement has a stable id, `REQ-<AREA>-<n>`. Detailed rules live in the behaviour documents
linked from each area.

## Platform (PLAT)

- **REQ-PLAT-1** Coda runs on macOS 26 or newer on Apple silicon, as a native SwiftUI and AppKit app.
- **REQ-PLAT-2** Coda follows native macOS behaviour for keyboard focus, first click, inactive
  windows, accessibility, menus and window resizing. Shortcuts that are also text keys (Space, ⌘←,
  ⌘→, ⌘↑, ⌘⌫) edit the text while a text field is in use, and window commands wait while a sheet or
  alert is open. Space presses a button that has the keyboard, and else plays or pauses, also from a
  list. Back and Forward also work with the trackpad swipe and the mouse's side buttons.
- **REQ-PLAT-3** Coda responds to media keys and publishes the current track to macOS Now Playing.

## Server and account (SRV)

- **REQ-SRV-1** Coda connects to one Navidrome or OpenSubsonic server with a server address,
  username and password.
- **REQ-SRV-2** Release builds store the login only in the Keychain. Debug builds also keep a
  development copy, described in [Developing Coda](development.md).
- **REQ-SRV-3** Coda supports sign-in, reconnect and sign-out, and reports an unreachable server
  without exposing its address in logs.
- **REQ-SRV-4** When macOS blocks plain http to the typed address, Coda says so and names the
  addresses that work ([Installing Coda](install.md#requirements)).
- **REQ-SRV-5** While the server cannot be reached, Coda keeps trying and connects once it answers.
  It waits 2 seconds before the first try and up to 60 seconds between later ones. It does not
  retry a refused login, and it stops when the user edits the login.
- **REQ-SRV-6** Over https Coda connects and plays only when macOS trusts the server's certificate.

## Library and browsing (LIB)

- **REQ-LIB-1** Coda offers Home, Artists, Albums, search from every page, album, artist and playlist
  pages, and Now Playing.
- **REQ-LIB-2** Artist pages separate albums, EPs and singles, live albums, compilations and
  appearances, oldest or newest first. Album detail shows multidisc releases by disc.
- **REQ-LIB-3** Compilations show each track's artist, and playlists and plain songs always do.
  Various Artists opens as a compilation collection.
- **REQ-LIB-4** Users can rate albums and see their ratings while browsing and in Now Playing.
- **REQ-LIB-5** Artists and Albums show letters, dates, years or ratings as headings.
- **REQ-LIB-6** Home's Recently Played marks unfinished albums and resumes them
  ([album resume](behaviour/album-resume.md)).
- **REQ-LIB-7** Pages come back as they were left and refresh in the background without flashing.
- **REQ-LIB-8** Search shows results from the first letter. Return opens the best match and never
  plays.
- **REQ-LIB-9** Home shows Favourites: the albums marked as favourites, newest mark first.
- **REQ-LIB-10** Albums can be marked as favourites on their page, in Now Playing and in their menu,
  and found on Home and in Albums. Songs and artists have no favourites.

## Queue (QUEUE)

- **REQ-QUEUE-1** The queue is visible and editable: selection, drag-and-drop reordering, removal,
  undoable Clear Queue and saving as a playlist. Home lists a saved playlist at once.
- **REQ-QUEUE-2** The queue shows three or more songs of one album in a row as an album
  ([queue grouping](behaviour/queue-grouping.md)). Playlists
  list every song on its own.
- **REQ-QUEUE-3** The queue is a column beside the page. Only the user shows or hides it, and Coda
  remembers that.
- **REQ-QUEUE-4** Coda supports OpenSubsonic queue handoff with other clients. A queue
  from another client is offered by a toolbar button that shows only while there is an offer. Coda
  never changes the page, scrolls or closes Now Playing for it. An offer comes only while nothing plays
  here. Not Now drops it until a client saves its queue again or the user signs out, also over a
  reconnection or a restart.
- **REQ-QUEUE-5** Coda keeps its own queue on this Mac and restores it on launch, paused at its
  place, whatever other clients saved ([ADR-0008](adr/0008-own-queue-on-disk.md)). A place saved at
  the very end of a song resumes just before that end.

## Playback (PLAY)

- **REQ-PLAY-1** Coda streams the original file format without server transcoding.
- **REQ-PLAY-2** Track transitions are sample-exact gapless in common formats.
- **REQ-PLAY-3** Coda supports play, pause, seek, skip and scrobbling to the server.
- **REQ-PLAY-4** Optional ReplayGain chooses album or track gain automatically
  ([ReplayGain](behaviour/replaygain.md)).
- **REQ-PLAY-5** Coda records unfinished albums as bookmarks other clients can read
  ([Album Resume Bookmark protocol](behaviour/album-resume-bookmarks.md)).
- **REQ-PLAY-6** When a song cannot be played, Coda says so and keeps its place: Play tries the same
  song again from where it stopped, or from the start if it never played.
- **REQ-PLAY-7** When the queue has finished, it stays listed, the playback controls stay visible and
  Play starts it again from its first song. Songs added to it become the current ones, paused.
- **REQ-PLAY-8** Volume and mute have menu commands and shortcuts.

## Appearance (UI)

- **REQ-UI-1** The interface is dark and artwork-led, with accents derived from album covers and
  artist pictures, and Liquid Glass controls. One accent per window: the opened album's or artist's,
  else the playing album's ([colours](behaviour/colours.md)).
- **REQ-UI-2** Now Playing is a dedicated immersive view whose cover, background and accents follow
  every track change.
- **REQ-UI-3** Navigating from Now Playing (toolbar, menu, artist or album link) opens the new page
  beneath it, then Now Playing closes over it. What else closes it is in
  [interface behaviour](behaviour/ui.md#bp-ui-1-closing-now-playing). It never opens by itself while
  a sheet or alert is open.
- **REQ-UI-4** A cover keeps its picture until the next one has loaded. A missing cover is a symbol
  on a grey square, never an empty slot.
- **REQ-UI-5** Coda uses the system's controls. Each exception is listed with its reason in
  [interface behaviour](behaviour/ui.md#bp-ui-3-exceptions-to-system-controls).
- **REQ-UI-6** Every album, artist and playlist opens with a click on its cover or row. Albums and
  playlists play with ▶, songs with a double-click or Return, and with ▶ where their row has a cover
  outside the queue. All four can be dragged to the queue and have a menu.
- **REQ-UI-7** A song change never moves anything in Now Playing; long text is cut.
- **REQ-UI-8** VoiceOver reaches everything that otherwise appears only under the pointer.

## Privacy (PRIV)

- **REQ-PRIV-1** Coda contains no analytics, advertising or tracking and talks only to the server
  the user configured.
- **REQ-PRIV-2** Logs, errors and diagnostics never contain credentials, the server address or
  library contents.
- **REQ-PRIV-3** Artwork is cached in memory only ([ADR-0003](adr/0003-memory-only-artwork-cache.md)).
- **REQ-PRIV-4** The queue's file on this Mac holds no credentials or server address. Only the user
  can read it, and signing out deletes it.
