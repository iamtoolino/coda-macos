# Coda — Album-First Navidrome Client for macOS

Coda is a focused native macOS client for Navidrome and compatible OpenSubsonic servers. It keeps
artwork, albums, and the listening queue at the center of the experience.

Website: [coda-macos.vercel.app](https://coda-macos.vercel.app/)

Coda is an independent community project and is not affiliated with or endorsed by Navidrome.

<p align="center">
  <img src="screenshots/Home.png" width="49%" alt="Coda home screen">
  <img src="screenshots/Album.png" width="49%" alt="Coda album view">
</p>

<p align="center">
  <img src="screenshots/nowplaying.png" width="49%" alt="Coda Now Playing screen">
  <img src="screenshots/search.png" width="49%" alt="Coda search results">
</p>

## Highlights

- Artwork-led native macOS design with album-derived colors and Liquid Glass controls.
- Album-first browsing with chronological discographies, multidisc releases, ratings, and search.
- While you scroll Albums or Artists, the toolbar quietly names what is on screen, such as
  "Added in September" or "A – C".
- Proper artist credits: compilations show each track's artist, and Various Artists opens as a
  compilation collection.
- A visible, editable queue with drag-and-drop, album grouping, and queue handoff.
  In narrow windows it slides in from the right edge.
- Original-format playback with sample-exact gapless transitions in common formats, plus seeking,
  scrobbling, and saved queue restoration.
- Optional ReplayGain (Playback → ReplayGain) that picks album or track gain automatically.
- Home marks unfinished albums and picks them up where you left off.
- Native media keys, macOS Now Playing integration, and a dedicated immersive Now Playing view.

## Install

Coda needs macOS 26 or newer on an Apple silicon Mac and a Navidrome server or compatible
OpenSubsonic implementation.

Download the macOS arm64 ZIP from the latest GitHub release, extract `Coda.app`, and move it to
`/Applications`. The app is not notarized. After reviewing the source, you can remove macOS
quarantine from a downloaded build with:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

[Installing Coda](docs/install.md) covers checksums and first launch.
To build from source, see [Developing Coda](docs/development.md).

## Documentation

- [Requirements](docs/requirements.md): what Coda does, with `REQ` ids.
- Behaviour rules, with `BP` ids: [ReplayGain](docs/behaviour/replaygain.md),
  [queue and playlist grouping](docs/behaviour/queue-grouping.md),
  [album resume](docs/behaviour/album-resume.md), [interface behaviour](docs/behaviour/ui.md),
  [design language](docs/behaviour/design-language.md),
  [colours from covers](docs/behaviour/colours.md) and the
  [Album Resume Bookmark protocol](docs/behaviour/album-resume-bookmarks.md).
- [Architecture decisions](docs/adr/), with `ADR` ids.
- Guides: [installing](docs/install.md), [artwork cache tuning](docs/artwork-performance.md),
  [developing](docs/development.md), [releasing](docs/releasing.md) and [the website](docs/website.md).
- [Release notes](docs/release-notes.md).

## Privacy

Coda contains no analytics, advertising, or tracking SDK. It communicates only with the server
configured by the user.

Artwork responses are cached only in memory and are discarded when Coda exits. The artwork cache
does not intentionally write OpenSubsonic authentication values or request URLs to disk.

## License

Copyright 2026 iamtoolino.

Coda's source code is licensed under the [Apache License, Version 2.0](LICENSE). Bundled libraries
retain their respective licenses; their notices are included in the built app.
