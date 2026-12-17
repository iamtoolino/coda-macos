# Coda — Album-First Navidrome Client for macOS

Coda is a focused native macOS client for Navidrome and compatible OpenSubsonic servers. It keeps
artwork, albums, and the listening queue at the center of the experience.

Website: [coda-macos.vercel.app](https://coda-macos.vercel.app/)

Coda is an independent community project and is not affiliated with or endorsed by Navidrome.

## Highlights

- Artwork-led native macOS design with album-derived colors and Liquid Glass controls.
- Album-first browsing: artist pages separate albums, EPs and singles, live albums, compilations and
  appearances, and multidisc releases show their discs.
- Ratings and favourites, with a shelf of favourite albums on Home.
- Search from every page, with results from the first letter.
- Proper artist credits: compilations show each track's artist, and Various Artists opens as a
  compilation collection.
- A visible, editable queue beside the page, with drag-and-drop, album grouping, saving as a playlist
  and handoff between devices. Coda brings its own queue back at launch.
- Home marks unfinished albums and picks them up where you left off.
- An immersive Now Playing view with the playing album or playlist beside the cover.
- Original-format playback with sample-exact gapless transitions in common formats, plus seeking and
  scrobbling.
- Optional ReplayGain (Playback → ReplayGain) that picks album or track gain automatically.
- Native media keys and macOS Now Playing integration.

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

The queue is kept in a private file on this Mac, without login or server address.

## License

Copyright 2026 iamtoolino.

Coda's source code is licensed under the [Apache License, Version 2.0](LICENSE). Bundled libraries
retain their respective licenses; their notices are included in the built app.
