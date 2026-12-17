# Release notes

## Coda 3.0.0

### What's new

Coda has a new interface, from the Home page to Now Playing.

- **Home** shows the albums you played last, with a small pie on those you didn't finish. Below them come new albums, your favourites and your playlists.
- **Favourites:** mark an album with the heart beside its stars. Favourites have a shelf on Home and a sort in Albums.
- **Now Playing** takes the whole window and shows the playing album or playlist beside the cover.
- **Artist pages** separate albums, EPs and singles, live albums, compilations and appearances on other albums.
- **Search** opens from every page and shows results from the first letter.
- **The queue** is a column that you show or hide in any window size.
- **The playback controls** show the cover and song with a thin seek line. Click the cover to open Now Playing.
- **More keyboard shortcuts:** ⌘1 to ⌘3 for the sections, ⌘] for Forward, ⌘L for the current song, ⌥⌘I for the queue, ⇧⌘F for Favourite and 0 to 5 to rate the album in Now Playing.

### Improvements and fixes

- Coda keeps its queue on this Mac and brings it back at launch, even if another app has saved its own since. Signing out deletes it.
- A queue from another device is offered by a button in the toolbar. Coda no longer moves you to Home for it.
- Quitting Coda while it is paused no longer overwrites a newer queue from another device.
- If the server can't be reached, Coda keeps trying and connects once it answers.
- When a song can't be played, Coda says so and keeps its place. A finished queue stays listed and can be played again.
- Names, searches and logins with a plus sign now work.
- "Now playing" is reported to the server only when a song really plays.

### Security

- Over https, Coda now checks the server's certificate for music too, not only for the library and covers. If you use Coda over https outside your home network, please update.

### Changed or removed

- Albums can no longer be sorted by Most Played, and artists are always sorted by name.
- Home no longer has Continue Listening. Unfinished albums are marked in Recently Played instead, and ▶ resumes them. The Recent Releases shelf is gone too; the sort in Albums stays.
- The toolbar no longer names the place while you scroll. Headings in Artists and Albums do that now.
- A server address that contains a login (`https://user:password@…`) is no longer accepted. Enter the username and password in their own fields.

### Installation

Requires macOS 26 and Apple Silicon. Download the ZIP, extract Coda, and move it to Applications.

Coda is not Developer ID signed or notarized. If macOS blocks the downloaded app, after verifying you trust this release, run:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

## Coda 2.4.0

### What's new

- As you scroll Albums or Artists, the toolbar shows where you are in the collection—for example, the visible letters, dates, or play counts. The label stays out of the way when you are at the top.

### Installation

Requires macOS 26 and Apple Silicon. Download the ZIP, extract Coda, and move it to Applications.

Coda is not Developer ID signed or notarized. If macOS blocks the downloaded app, after verifying you trust this release, run:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

## Coda 2.3.0

### What's new

- Optional ReplayGain matches playback loudness using your music's tags. Turn it on in Playback → ReplayGain; Coda automatically chooses album or track gain to keep an album's dynamics intact.
- Compilation albums now show each track's artist, and Various Artists opens a collection of compilations.
- Coda has a new app icon and matching placeholder artwork.

### Improvements and fixes

- Clear Queue can now be undone.
- Standalone tracks now show their own cover art in queues and playlists.
- Now Playing artwork grows more naturally in tall windows.
- Reduced CPU use while Coda is visible during playback by avoiding unnecessary redraws.

### Installation

Requires macOS 26 and Apple Silicon. Download the ZIP, extract Coda, and move it to Applications.

Coda is not Developer ID signed or notarized. If macOS blocks the downloaded app, after verifying you trust this release, run:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

## Coda 2.2.1

### Fixes and improvements

- Resuming an album now queues the whole album and starts at your saved track, with the playing track in view.
- When a queue arrives from another device, Coda brings the Continue Playing card into view on Home, even if Home was previously scrolled down.

### Installation

Requires macOS 26 and Apple Silicon. Download the ZIP, extract Coda, and move it to Applications.

Coda is not Developer ID signed or notarized. If macOS blocks the downloaded app, after verifying you trust this release, run:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

## Coda 2.2.0

### What's new

- **Continue Listening:** pick up an album where you left off, including across compatible Coda clients using the same server account. Open it from Home, then play the remaining tracks, append them to your queue, or drag the Resume label to place them exactly where you want.
- **Queue in smaller windows:** move your pointer to the right edge to reveal a sliding queue. Wider windows keep the queue visible as before.

### Fixes and polish

- Smoother artwork colors and more reliable Now Playing background updates.
- Cleaner rating animations, without unrelated stars briefly dimming.
- Search is ready to type into when you open it or return from a result.
- Clearer section headings, more consistent track-selection highlights, and working Select All in the compact queue.

### Installation

Requires macOS 26 and Apple Silicon. Download the ZIP, extract Coda, and move it to Applications.

Coda is not Developer ID signed or notarized. If macOS blocks the downloaded app, after verifying you trust this release, run:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

## Coda 2.1.1

Coda 2.1.1 is a small polish update for the queue and Now Playing.

### Improvements and fixes

- The queue now reveals the playing album more naturally. Short albums stay visible as a whole,
  while long and multidisc albums keep useful tracks ahead in view without unnecessary jumps.
- Artwork and colors now change together when Now Playing moves from one album to another, avoiding
  a brief mismatched background during the transition.

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-2.1.1-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This build keeps Coda's stable development signature, but it is not Apple Developer ID signed or
notarized. macOS may quarantine a build downloaded from GitHub. After reviewing the source and
moving the app into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.

## Coda 2.1.0

Coda 2.1 makes large libraries faster to browse, adds playback handoff from other compatible apps,
and brings richer colors and smoother transitions throughout the player.

### What's new

- **Continue Playing:** When another compatible Navidrome or OpenSubsonic app updates the play
  queue, Coda can offer to continue from the same track and position.
- **Faster album browsing:** Large album collections now appear sooner and continue loading as you
  scroll, with retry controls if a page fails to load.
- **Better artwork colors:** Coda chooses more natural accent colors from album artwork, including
  better handling of dark and monochrome covers. Color changes in Now Playing are now animated.

### Improvements and fixes

- The visible queue now advances at the correct moment when moving between gapless tracks.
- Artwork, backgrounds, and colors remain steadier during track changes, queue replacement, and
  transitions within the same album.
- Playback failures now appear directly in the compact player, where pressing Play retries the
  track.
- Queue scrolling follows the playing track more reliably, and drag-and-drop no longer uses stale
  positions after scrolling.
- Search is quicker to reuse: returning from a result focuses the existing query, while selecting
  Search again starts fresh.
- Songs use album-artist information when available, improving names and grouping for compilations
  and guest-heavy albums.
- Saved queues restore more reliably after relaunch, and queue saving no longer delays quitting.

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-2.1.0-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This build keeps Coda's stable development signature, but it is not Apple Developer ID signed or
notarized. macOS may quarantine a build downloaded from GitHub. After reviewing the source and
moving the app into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.

## Coda 2.0.0

Coda 2.0 is a comprehensive refinement of the album-first Navidrome player, touching nearly every
part of the experience while keeping Coda focused, native, and artwork-led.

### Highlights

- Adds a dedicated immersive Now Playing view with playing-album artwork, ratings, and direct
  artist and album navigation.
- Redesigns artist and album pages with fluid layouts, chronological discographies, cleaner
  multidisc presentation, and more consistent artwork-led color behavior.
- Expands the visible queue with playlist saving, improved multi-selection, native keyboard
  shortcuts, refined drag-and-drop, and clearer active-queue styling.
- Refines the compact playback and volume controls while preserving native media-key and macOS Now
  Playing integration.
- Improves playback and scrobbling correctness, including natural-completion scrobbles and duplicate
  protection after queue restoration.
- Hardens connection, sign-out, rating, queue, and session transitions against stale asynchronous
  work.
- Improves artwork sharpness and responsiveness with Retina-matched sizing and bounded processing.
  Coda no longer keeps a persistent artwork cache on disk: it uses a modest in-memory cache while
  running and relies on Navidrome's persistent image cache between launches.
- Strengthens release packaging with debug-only debugger entitlements, complete bundled dependency
  notices, redacted diagnostics, and expanded automated verification.

### Optional artwork cache tuning

Coda works with Navidrome's default configuration. For large libraries, increasing Navidrome's
image-cache limit can keep more resized covers ready to serve and improve artwork loading. See
[Optional Navidrome artwork cache tuning](https://github.com/iamtoolino/coda-macos/blob/v2.0.0/docs/artwork-performance.md)
for Docker Compose and `navidrome.toml` examples.

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-2.0.0-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This build keeps Coda's stable development signature, but it is not Apple Developer ID signed or
notarized. macOS may quarantine a build downloaded from GitHub. After reviewing the source and
moving the app into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.

## Coda 1.2.0

Coda 1.2 makes the queue more capable and gives the interface another round of macOS polish.

### Highlights

- Adds Finder-style track selection in album views and the queue: click to select, Shift-click for a range, and Command-click to add or remove individual tracks.
- Moves or removes selected queue tracks as a group and lets selected album tracks be dragged into the queue together.
- Restores the queue scrolled to the current track.
- Hides the playback capsule cleanly when playback reaches the end of the queue.
- Remembers the playback volume between launches.
- Keeps artwork colors tied to the visible album when delayed artwork work completes, preventing stale colors after reopening the window.
- Restores artwork styling across the title bar when the main window is reopened.
- Polishes automatic connection startup so transient connection states no longer flash as failures.
- Raises the main library content to make better use of the window.

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-1.2.0-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This build keeps Coda's stable development signature, but it is not Apple Developer ID signed or notarized. macOS may quarantine a build downloaded from GitHub. After reviewing the source and moving the app into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.

## Coda 1.1.0

Coda 1.1 makes queue handoff and resumed playback feel immediate and dependable.

### Highlights

- Restores the saved queue at the correct track and playback position.
- Resumes remote FLAC playback through libmpv's native seek path, eliminating the previous delay and audible pre-seek artifact.
- Accepts Play and macOS media-key commands immediately while a restored stream is loading.
- Keeps mpv's safe built-in network recovery, including transitions between wired and Wi-Fi connections.
- Keeps playback state synchronized when directly starting or naturally reaching the final queue track.
- Filters performer-only entries from artist search results so the artist section contains actual album artists.
- Preserves entered login details after a failed connection attempt.
- Uses an adaptive playback clock for smooth visible progress with lower background activity.
- Disables the unsupported macOS window tab interface.

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-1.1.0-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This build keeps Coda's stable development signature, but it is not Apple Developer ID signed or notarized. macOS may quarantine a build downloaded from GitHub. After reviewing the source and moving the app into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.

## Coda 1.0.0

Coda 1.0 is the first public release of the album-first Navidrome client for macOS.

### Highlights

- Artwork-driven native macOS interface with dynamic album colors and Liquid Glass controls
- Gapless album playback powered by the bundled libmpv engine
- Artist discographies, album and playlist views, multidisc releases, ratings, and search
- Fully editable drag-and-drop queue with cross-client Navidrome queue handoff
- Original-format streaming, media keys, macOS Now Playing integration, and reliable scrobbling
- Secure Navidrome login stored in macOS Keychain
- Persistent artwork caching for fast launches and responsive browsing

### Requirements

- macOS 26 or newer
- Apple silicon
- Navidrome or a compatible OpenSubsonic server

### Installation

Download `Coda-1.0.0-macOS-arm64.zip`, extract `Coda.app`, and move it to `/Applications`.

This first build uses Coda's stable development signature but is not Apple Developer ID signed or
notarized. macOS may quarantine the GitHub download. After reviewing the source and moving the app
into place, remove the quarantine attribute:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

The SHA-256 checksum is attached separately.
