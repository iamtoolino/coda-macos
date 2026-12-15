# Developing Coda

## Build and test

Install Xcode 26 or newer, which brings Swift and the asset catalog compiler, and the build
dependencies:

```sh
brew install meson ninja pkg-config libunibreak graphite2 freetype fribidi harfbuzz libpng
```

Build and open the app, then run the automated tests:

```sh
./scripts/build-app.sh release
open .build/Coda.app
swift test
```

`scripts/build-app.sh` builds a debug app when no configuration is given. Debug builds go to
`.build/debug-app/Coda.app` and release builds to `.build/Coda.app`, so neither replaces the other.

## Debug builds and login storage

Debug builds store the server URL, username and password as plaintext JSON at
`~/Library/Application Support/Coda/DevelopmentLogin.json`, with file mode `0600` and a newly
created Coda directory mode `0700`. If that file is absent, a debug launch reads an existing
Keychain login and automatically copies it to this file. Release builds use Keychain only and do
not read or remove the development file.

Debug sign-out removes both the file and the Keychain login; release sign-out removes only the
Keychain login. To remove the plaintext copy without signing out, delete that file and use a
release build: launching debug again can recreate it from Keychain. Keep the development file out
of shared reports and backups.

## Offline audio-output checks

These checks compile the production C bridge into a test harness and render synthetic audio
through the bundled libmpv. They use no server, credentials or audio device. Build libmpv first.

### ReplayGain

```sh
python3 scripts/check-replaygain-output.py
```

Renders synthetic tones to WAV files under `.build/replaygain-output-check/` and checks PCM
scaling, per-file transitions, updated same-URL next gain and disabling gain. Policy and
occurrence-state checks remain in `swift test`.

### Gapless playback

```sh
python3 scripts/check-gapless-output.py
```

Encodes synthetic tracks with odd sample counts as FLAC, Opus, MP3, AAC/M4A (FFmpeg and, when
`afconvert` is present, Apple's encoder) and Ogg Vorbis, then renders queues through the
production bridge. Each case serves the files locally, over HTTP with ranges, and over HTTP
without a length, and requires exactly the encoded number of samples with no shifted or missing
audio at any transition. It needs the `ffmpeg` command-line tool; formats whose encoder
Homebrew's FFmpeg lacks (for example `libvorbis`) are skipped. Bundled FFmpeg carries the small
gapless fixes in `scripts/patches/ffmpeg/`.

## Documentation rules

- `README.md` introduces Coda and lists the features of the current release.
- `docs/requirements.md` owns what Coda does (`REQ-<AREA>-<n>`).
- `docs/behaviour/` owns detailed product rules (`BP-<AREA>-<n>`), one file per subsystem.
- `docs/adr/` owns architecture decisions (`ADR-<nnnn>`), one file per decision.
- `docs/install.md`, `docs/artwork-performance.md`, `docs/development.md`, `docs/releasing.md` and
  `docs/website.md` are the guides.
- `docs/release-notes.md` holds the notes of every published release, newest first.

Each fact has one owning document; others link to it. Documents describe the current state and are
rewritten in place, without dates or change history. A change to behaviour updates its owning
document in the same commit. Code comments and test names cite the `REQ`, `BP` or `ADR` id they
implement. Ids are never reused; a retired rule's id is left out rather than renumbered.

`docs/` is also the website root, so everything in it is public.

Released apps link to `docs/artwork-performance.md` on `main`; keep that path.
