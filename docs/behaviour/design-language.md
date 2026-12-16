# Design language

The look of every page: type, spacing, covers, colours, marks, controls and motion, in points. Coda is dark only,
SwiftUI on macOS 26. Other documents own the rules this one draws: which controls are the system's and why some are not
([ADR-0006](../adr/0006-system-controls-first.md), [BP-UI-3](ui.md#bp-ui-3-exceptions-to-system-controls)), how pages
behave ([interface behaviour](ui.md)), which colour applies and how it is made ([colours from covers](colours.md)) and
the queue's rows ([queue presentation](queue-grouping.md)).

## BP-DL-1 Type

System font (SF Pro).

| Role | Size / weight | Ink | Used for |
| --- | --- | --- | --- |
| `display` | 40 bold, tracking −0.015 em, on Album, 44 on Artist: one line, scales to 28, then 2 lines; 30 on Playlist: up to 3 lines, then cut | primary | detail-page titles |
| `title` | 26 bold, one line, cut (the whole title as tooltip) | primary | Now Playing song title |
| `title2` | 20 semibold | `text` accent | artist link under a title (17 in Now Playing) |
| `row` | 15 regular | primary | song rows, artist rows, search rows, Playlists, discography (its year 13 semibold) |
| `body` | 13 regular; 13 medium under covers | primary | queue, popovers, menus, names under covers |
| `detail` | 12 regular (13 in detail-page header lines) | secondary | subtitles ("artist · year"), genres, lengths (`.monospacedDigit()`) |
| `small` | 11 regular | tertiary | track numbers, totals |
| `caps` | 11 semibold, uppercase, tracking 1.1 | secondary; a count in quaternary | shelf and section headings ("RECENTLY PLAYED"); Up Next's heading (ALBUM, EP, LIVE…, PLAYLIST, UP NEXT) |
| `caps.index` | as `caps` | `text` accent | index headings: letters (Artists), dates, years, stars (Albums) |

Ink (`CodaInk`, white on the window): primary 92 %, secondary 60 %, tertiary 42 %, quaternary 28 % (counts, empty
stars, bar tracks; it never carries information alone).

- **Ink rule:** all text on the window (pages, the queue column, shelves) takes `CodaInk`; the semantic `.primary` and
  `.secondary` only inside the system's popovers, menus, sheets and glass. A selected row's text is the selection's own
  white (`RowInk`).
- **Lengths:** a song's is "4:10". Every other length (an album, a disc, a playlist, a run, the queue) is one short form
  to the nearest minute, at least "1m": "38m", "1h 11m" (`formatCollectionDuration`). VoiceOver hears it in words
  ("1 hour 11 minutes"). It is rounded once, from the server's length of the album or the songs' lengths added up, never
  from rounded parts, so one album reads the same on its page, in Now Playing and in the queue.
- `caps.index` is one rule for letters, dates, years and stars, so the Artists, Albums and Artist page headings match.

## BP-DL-2 Spacing and rows

| Token | pt | Use |
| --- | --- | --- |
| hair | 2 | title → subtitle in a row; bar under a cover |
| xs | 4 | badge inset in rows, icon ↔ count |
| s | 8 | cover → caption, between buttons |
| m | 12 | heading → its content |
| l | 16 | grid gutter, top of every page under the toolbar |
| xl | 24 | gutter between list columns (search albums, artists list) |
| section | 32 (30 on Home) | between sections |
| page | 40 | left and right page margin on every page; the gutter between a detail page's picture and its text column |

- A page column narrower than 640 takes 24 for page and section.
- The first element of every page starts 16 under the toolbar at the page margin, so switching sections never moves the
  left edge.

| Row | Height | Cover |
| --- | --- | --- |
| album song row | 32 | none |
| queue song row in an album block | 24 | none |
| queue album header | 56 | 44 |
| queue song outside a block | two lines | 30 |
| search song row | 40 | 30 |
| playlist song row | 48 | 40 |
| Home Playlists row | 60 | 50 |
| two-line list row (Artists) | 56 | 44 circle |
| discography row (Artist page) | 72 | 64 |

**Album song list:** the number column (22, right-aligned, `small`) starts at the header's x, then 16, so titles start at
x + 38; the length stands at the right (`detail`). No rules between rows and no total line under the songs: the count
and the length are in the header line. The first song sits 18 under the header.

## BP-DL-3 Covers

| Where | Size | Radius |
| --- | --- | --- |
| queue, search songs, capsule | 30–44 (capsule 32) | 4 |
| Home Playlists rows, the Continue popover | 50 | 6 |
| search albums | 52 | 6 |
| Artist discography | 64 | 6 |
| Home Recently Played wall | 76, 12 between; the wall adds columns up to 10, then its covers grow with the big cover up to 104, then columns come again | 6 |
| Home New in Library | up to 160, 20 between, filling the row (140 at 1280 wide with the queue column) | 8 |
| Home Favourites | up to 104, 16 between columns, 12 between rows, two rows (one when all fit in it), at least four columns | 6 |
| Albums grid | 128–180 | 8 |
| Home last-played album | `2 × wall tile + 48` (200 at the wall's 76), bottom-aligned with the wall | 8 |
| Album, Playlist picture | `clamp(min(0.42 × (page − both margins), height − 290), 210, 400)`, in steps of 8 (224 at the 600 minimum page column) | 10 (8 under 300) |
| Artist photo | `clamp(min(0.36 × page, height − 300), 210, 360)`, in steps of 8 | 10 (8 under 300), square on its own page |
| Now Playing beside Up Next | `min(height − 264, page − 480, 600)`, at least 180; Up Next 336–440 wide, beside the cover from a window width of 840, whatever the height | 10 (8 under 300) |
| Now Playing alone (window under 840 wide, centred, whatever the height) | `clamp(min(page − 80, height − 264), 180, 600)` | 10 (8 under 300) |
| artist circles | 104 (Artists' Recently Played, gaps from 24, filling the row), 88 (search), 44 (Artists list) | circle |

- **No stacked layout:** the page column is never under 600, so picture and header always stand side by side (at 600:
  picture 224, text column 304).
- **Radius steps:** under 48 → 4, under 120 → 6, under 300 → 8, else 10; continuous corners. Artists are circles
  everywhere except on their own page.
- **Presence:** a flat 0.5 edge in white 14 % on every cover, so black covers show on the black window. Shelf covers
  have no shadow. Home's big cover has a glow in the album's `raw` accent (45 %, radius 32, y 14) and a black shadow
  (55 %, radius 14, y 10), drawn from plain shapes under the cover. An Album or Playlist picture has a black shadow (45 %,
  radius 18, y 10), Now Playing's cover one at 40 % (radius 22, y 12).
- **Missing cover:** the system `music.note` symbol on a quaternary square (`person.fill` for an artist, `square.stack` on
  the Various Artists page); a row never has an empty slot (REQ-UI-4).
- **Repetition:** a cover appears once per window where it can. The playing album is never hidden in a shelf, grid,
  discography or search; it is marked (BP-DL-6). Home's Recently Played wall and big cover leave it out (BP-UI-10). The
  queue shows a cover once per album block, the capsule its 32 one (hidden under Now Playing), Now Playing the one big
  cover.

## BP-DL-4 Accent roles

Two colours, never mixed ([colours from covers](colours.md)):

- **App accent, Graphite** `#6C6C71` (build-time `AccentColor`, sRGB): grey plates with white text and quiet grey rings,
  so the album colour stays the only hue. It applies while System Settings' accent is Multicolor. The system draws it:
  selection, focus rings, the search field ring, the menu highlight, the drop line. Sign In and the Save sheet's buttons
  are filled with the window's album accent instead.
- **Album accent:** each role is read from the theme ([ADR-0007](../adr/0007-one-owner-for-cover-colours.md)), never
  picked by a view. Which album's accent a page takes is [BP-COL-1](colours.md#bp-col-1-which-accent-applies); the
  numbers are [BP-COL-2](colours.md#bp-col-2-palette).

| Role | Use | Examples |
| --- | --- | --- |
| `raw` (fill) | fills and symbols | ▶ glyph, stars, hearts, the speaker glyph, seek line, backdrop glows, the big cover's glow |
| `text` | any text in the accent | artist link, playing song title, index headings, exact search match |
| `onAccent` | text or a glyph on a `raw` fill | the Sign In label |

- No tile uses its own accent for text on a page whose backdrop has another accent. Fills may use a tile's own `raw`.
- **The capsule's glass** is tinted, not clear: the palette's glass colour at 40 %, so it reads calm over any page,
  light covers included. Its seek fill is `raw`; its text and glyphs are white at fixed strengths, never accent text.
- **Toolbar glyphs** (Show/Hide Queue, Continue, the speaker in Now Playing) take the toolbar's own label colour, never
  the accent.

## BP-DL-5 Backdrop

One layer behind the page, the queue column and the toolbar, on every page and in Now Playing (BP-COL-3). Bottom to top:

1. base `#090B0D`;
2. the cover: the 192 px rendition blurred once at radius 72, kept by cover id, drawn scaled 1.2, saturation 0.78,
   opacity 0.15 (0.30 under Now Playing);
3. big glow: the backdrop colour at 0.34 × strength → clear, centre (0.34, 0.46), radius 24 → 0.72 × the window's longer
   side;
4. small glow: the backdrop colour at 0.26 × strength → 0.08 × strength → clear, centre (0.34, 0.36), radius 8 → 0.48 ×
   the longer side;
5. vignette: clear → black 48 %, centre (0.50, 0.43), from 0.24 × the shorter side to 0.78 × the longer side;
6. diagonal, top-leading to bottom-trailing: black 18 % → `#06080A` 48 % → black 72 %.

The backdrop colour and its strength are BP-COL-2's. The queue column lays black 36 % and the window's accent at 5 % over
the backdrop. When the accent changes, the whole layer cross-fades once (0.35 s, Core Animation). The Coda Status window
has no backdrop; the sign-in form and Can't Connect stand on the full window backdrop in the brand colour.

## BP-DL-6 Marks on covers

Which covers carry which mark is [BP-UI-7](ui.md#bp-ui-7-marks-on-album-covers). Their sizes:

| Cover size | Rating badge | Playing marker |
| --- | --- | --- |
| under 64 (rows, search, Playlists, queue) | none, and no rating in the text line either; rate from the context menu | none on the cover: speaker glyph (11, `raw` fill) before the title |
| 64–159 (Home wall 76, Favourites up to 104, Albums grid, discography 64) | 16 square, number 10, inset 5 | round chip 16, bottom-left, white glyph on dark glass |
| 160–299 (Home's big cover, large Albums grid) | 20 square, number 12, inset 7 | round chip 20, bottom-left |
| Album, Playlist and Artist page, Now Playing | none: an album's stars and heart are in the header, in Now Playing in Up Next's heading | none: the song row shows it |

- **Badge:** dark glass (black 78 %, a 0.5 white 14 % edge), radius 28 % of its size, top-right. Only when rated.
- **Never the word "Playing":** a glyph scales to small covers where a word would not. Badge and chip sizes follow the
  cover size.
- **Glyph:** `speaker.wave.2.fill` while playing, `speaker.fill` while paused. The queue's playing row uses the same
  glyph in the number column.
- **The chip slot** has three states: playing (the chip), unfinished (the pie, BP-DL-7) and nothing. Playing wins; ▶
  under the pointer takes the slot from both.

## BP-DL-7 Played and unfinished

One vocabulary for what the listener has done:

| State | Words and look | Where |
| --- | --- | --- |
| played | "Last Played" with a relative time | the facts under the album cover and the artist photo |
| unfinished | button "Resume Song 4" with "3 days ago" beside it; the pie on covers; a small pie in the saved song's number place | album page, Artist discography, Home's Recently Played |
| playing now | the speaker glyph, no word | everywhere |

- "Unfinished" text is always secondary grey, never the accent.
- **The pie:** a white pie (94 % on a quarter of that) to the saved song's place in the album, 10 inside a 16 dark-glass
  circle (13 in 20 on covers from 160), in the cover's chip slot, the same on every cover and in no album colour. The
  saved song's row carries one of 12 in `raw`. Only unfinished albums carry it; finished ones look like any cover. It comes from the album-resume bookmarks
  ([BP-AR-1](album-resume.md#bp-ar-1-product-behavior)); the Mac never infers it. It is a trimmed `Circle`: the system's
  circular gauge draws a ring far larger than 16.
- No progress bars under covers, and none in the Albums grid.
- **Times** are relative: "today", "yesterday", "3 days ago", "a week ago", "2 weeks ago", then "in March", with the
  year when it is another one.

## BP-DL-8 Buttons and controls

System controls first (ADR-0006). The ones of Coda's own are listed with their reasons in BP-UI-3.

| Control | Look | Built with |
| --- | --- | --- |
| Play ▾ | one glass capsule 28 high: a button (▶ in `raw`, 13 semibold label), a 16 divider, a chevron menu (indicator hidden, `CodaInk.secondary`) | `Button` + `Divider` + `Menu`, `.buttonStyle(.plain)`, `.glassEffect(.regular.interactive(), in: .capsule)` |
| stars | five stars in `raw`, outlined in quaternary when unset | five system buttons (BP-UI-3) |
| heart | 10 after the stars, wherever they can be clicked (BP-UI-6): 14, filled in `raw` when on, outlined in quaternary when off, in secondary under the pointer; click area 26 × 23 | `Toggle`, `.toggleStyle(.button)`, `.buttonStyle(.plain)` |
| pager ‹ › | circle 26, white 7 % fill, chevron 13 semibold at 65 %; the unusable one without fill at 20 % | `Button`, `.buttonStyle(.plain)`, disabled |
| Albums sort | pills while all six labels fit beside the count, else one pop-up button | `Picker(.segmented)` → `Picker(.menu)`, decided once per width bucket |
| Home, Artists, Albums | words, or symbols when the page is under 760 and the queue hidden; nothing lit in search and Now Playing, where they go under 700 | `Picker(.segmented)` at `.principal` |
| Show/Hide Queue | toolbar button `sidebar.trailing`, never lit: the column shows the state | `Button` with `Label("Show Queue"/"Hide Queue")`, not a toggle |
| Volume in Now Playing | speaker (`speaker.wave.1…3.fill`, `speaker.slash.fill` muted) left of Show/Hide Queue; a click slides the slider (120; 88 in windows under 1000) in left of the speaker, widens their glass to the left and lights the speaker | one toolbar item with `Slider` and `Button` |
| Search | a magnifier; open, a field as wide as the queue | `.searchable` (BP-UI-3) |
| Continue from another device | toolbar button `laptopcomputer.and.iphone` with a small dot, only while there is an offer | `Button` with `Label`, `.badge`, `.popover` |
| Artist page order | one arrow that turns with the order (`arrow.down` oldest first, `arrow.up` newest first) in `CodaInk.secondary`; tooltip "Oldest First" / "Newest First" | `Button`, `.buttonStyle(.plain)` |
| link | text in the `text` accent, underlined under the pointer | `.buttonStyle(.plain)` |
| ▶ on a cover | glass circle 28 (36 on covers from 180), bottom-left, BP-DL-10 | `Button` in an overlay |

- The window's buttons draw no focus ring, except covers, rows, Play ▾, stars, the heart, pagers, the order button and Show
  All; text fields keep theirs.
- Menus, context menus, popovers, sheets and alerts are the system's, unstyled. Their items are
  [BP-UI-5](ui.md#bp-ui-5-menus). There is no Get Info: an album's facts are on its page.

## BP-DL-9 Lists, tiles and shelves

- **Lists** (queue, songs, artists, discography, search, Playlists): no rules between rows; selection is the system's
  (Graphite, white text). The hover plate (white 6 %, radius 8) is on the Artists list, the discography, search albums
  and songs and Home Playlists, not on album songs, playlist songs, the queue or Up Next. The playing row gets no band,
  only its glyph and its title in the `text` accent; a playing artist's name stays white.
- **Tiles** (New in Library, Albums grid): the cover, then the name (`body` medium) and a `detail` line with the artist
  in New in Library and "artist · year" in the Albums grid, one line each, cut at the end. No text over covers except
  badges and chips. Home's wall and Favourites have no text: the heading line names the cover the pointer rests on (BP-UI-10).
- **Shelves:** pages of whole covers, ‹ › at the heading's right, a 0.26 s slide; never a cut-off cover at rest.
- **Hairlines:** only the inspector's divider (the system's).

## BP-DL-10 Interaction

- **Objects:** albums, artists and playlists open on a click; a song is selected. Covers of albums, playlists and songs
  play on ▶, except in the queue; everything drags and has a context menu (REQ-UI-6). A single click never starts
  playback except on ▶.
- **Hover:** nothing lifts. Covers from 64 show ▶ bottom-left only (28 glass circles, 36 on covers from 180; inset 4
  under 96, 8 from 96). A row with a cover under 64 shows the hover plate and dims that cover (black 45 %)
  with `play.fill` centred on it (white semibold, about 0.28 × the cover, never under 11): a click on the cover plays, a
  click on the text still opens or selects. That holds for search albums (plays the album) and songs, Home Playlists
  (plays the playlist) and playlist songs (plays from that song). Not on artist circles, queue rows, page pictures or Now
  Playing. Keyboard focus shows a ring, not ▶; Return opens the item or plays the song.
- **Rest:** ▶ comes once the pointer has rested on the cover or its row for 300 ms, and fades in. With it comes the name in
  the heading line, and the chip in its corner goes. All of it fades back as soon as the pointer leaves. A pointer that only
  passes changes nothing but a row's plate, which has no wait. Until ▶ shows, a click there opens or selects.
- **The capsule's cover** never shows ▶: under the pointer the cover and song line dim the cover (black 42 %, 55 % with
  Increase Contrast) under `arrow.up.left.and.arrow.down.right`, fading in 0.15 s, out the same; a click opens Now
  Playing.
- **Drag:** `.draggable` with the server's ids; the preview is the cover at 64 with a count. Drop targets: the queue
  column (the system's insertion line) and Now Playing (BP-UI-13).
- **Rating:** badges show a rating, stars edit it. The pointer over the stars previews, a click sets, a click on the
  same star clears; plain 0–5 over Now Playing; a Rating submenu in album menus.

**Keyboard** (all menu commands, no key monitors for shortcuts):

| Keys | Command |
| --- | --- |
| Space | Play/Pause |
| ⌘← ⌘→ | Previous Track, Next Track |
| ⌃⌘← ⌃⌘→ | Previous, Next album of the artist (Album page) |
| Return | opens or plays the selection |
| ⌘↑ | Up a Level (Album → Artist) |
| ⌘[ ⌘] | Back, Forward |
| ⌘1 ⌘2 ⌘3 | Home, Artists, Albums |
| ⌘F | Search |
| ⇧⌘F | Favourite (the current song's album in Now Playing, else the open album) |
| ⌘E | Show/Hide Now Playing |
| ⌘L | Go to Current Song |
| ⌥⌘I | Show/Hide Queue |
| ⌥⌘↑ ⌥⌘↓ ⌥⌘M | Volume Up, Volume Down (10 % steps), Mute |
| ⌘S | Save Queue as Playlist |
| ⌘⌫ | Clear Queue (⌘Z undoes it) |
| ⌘R | Refresh |
| ⌫ | Remove from Queue (while the queue has the keyboard) |
| Esc | closes the volume, then Now Playing, then the search, then clears the selection |

Type-select works in every list of names.

**Motion values** (the rules are [BP-UI-2](ui.md#bp-ui-2-motion-between-pages); `Motion` in the code):

| Motion | Value |
| --- | --- |
| page arrival (push, Forward, Back, section, Previous/Next Album) | opacity 0 → 1 and 24 into place, 0.22 s ease-out (`Motion.pageArrival`) |
| a root starting over, a search's first results | fade only, 0.18 s (`Motion.sectionFade`) |
| a step less than 150 ms after the one before | instant |
| shelf paging | 0.26 s slide |
| ▶ and the name of a cover the pointer rests on | after 300 ms, in 0.2 s, out 0.12 s, ease-out (`Motion.coverRest…`) |
| Now Playing's volume opening and closing | 0.28 s spring without bounce |
| Now Playing opening and closing | 0.34 s ease-in-out for everything it changes (`NowPlayingPresentationMotion`) |
| accent change | 0.35 s cross-fade of the backdrop |
| Reduce Motion | fades only, same durations |

Only opacity and position move: no blur, no scale on big images, no `matchedGeometryEffect` across pages, nothing that
animates layout but the system's own queue column, which the page follows, and the glass of Now Playing's volume. A new step drops the running one; nothing queues.

## BP-DL-11 Empty, loading and error states

The rules are [BP-UI-14](ui.md#bp-ui-14-connection-messages-and-empty-states). Their look:

| State | Look |
| --- | --- |
| sign in | app icon, "Welcome to Coda", Server Address, Username, Password, Sign In; errors under the fields (`Form(.grouped)`) |
| can't connect | the page column becomes `ContentUnavailableView` (`wifi.exclamationmark`, "Can't Connect to Server", "Coda keeps trying and connects once the server answers.", Try Again ⌘R, Edit Login…) (REQ-SRV-5) |
| empty queue | `ContentUnavailableView` in the queue column: "Queue Is Empty", "Drag albums, songs or artists here" |
| no search results | `ContentUnavailableView.search(text:)` |
| empty library | "No Albums Yet", "Add music to your server, then press ⌘R." |
| empty Albums sort | Top Rated: "No Rated Albums", "Rate an album and it shows up here."; Favourites: "No Favourites", "Click the heart on an album’s page." |
| empty playlist | "No Songs", "Save a queue as a playlist to fill it." |
| loading | the page draws what navigation already carries (title, cover, accent) at once; a `ProgressView` with a label only after 0.5 s and only with nothing to draw |
| failed page | "Couldn't Load Album" with Try Again; a page that has content keeps it |
| failed action | one system alert named after the action ("Couldn't Save Playlist", "Couldn't Save Favourite"), the reason, OK and Try Again |
| missing value | left out, or a plain default; never a stand-in made up by the client |

## BP-DL-12 Smooth everywhere

**The bar:** on an M-series Mac at 120 Hz, no dropped frame (Instruments' Animation Hitches shows none) while scrolling
any page, paging a shelf, stepping albums with ⌃⌘← ⌃⌘→, pushing and popping pages, switching sections, showing or
hiding the queue, opening Now Playing and live-resizing the window. Every page is checked before it counts as done.

- **Nothing waits for the network to move.** A push or a step to the previous or next album draws the header at once from
  what the tile already knows (name, artist, year, cover, accent) and runs its transition immediately; songs fill in when
  they arrive, in place, with no layout jump.
- **Prefetch the next step.** On the Album page the previous and next album's details and picture load in the
  background.
- **Covers are decoded off the main thread,** once per rendition, kept in memory by the rendition's address and read
  synchronously first ([ADR-0003](../adr/0003-memory-only-artwork-cache.md)). The page picture shows the smaller rendition
  at once and swaps to the sharp one without a fade.
- **Lists stay lazy and flat:** `LazyVGrid`, `LazyVStack` or `List` with stable ids; no `GeometryReader` per cell; no
  shadows that need offscreen passes on scrolling cells.

**Renditions** (asked from the server with `getCoverArt` and `size`; server-side tuning is in
[artwork cache tuning](../artwork-performance.md)):

| Use | pt | px at 2× | Rendition |
| --- | --- | --- | --- |
| rows, queue, search, capsule | 30–52 | 60–104 | 192 |
| Home wall, Favourites | 66–96 | 132–192 | 192 |
| Home wall, Favourites | above 96 | above 192 | 472 |
| artist circles | 44–104 | 88–208 | 192 |
| Albums grid, New in Library | 120–180 | 240–360 | 472 |
| backdrop | – | blurred | 192 |
| Album, Artist and Playlist picture | 210–400 | 420–800 | 960 |
| Now Playing | 180–600 | 360–1200 | 1440 |
