# ADR-0002 Play through an embedded libmpv with patched FFmpeg

## Decision

Coda plays audio through libmpv, built by `scripts/build-libmpv.sh` and bundled inside the app, with
a small C bridge (`Sources/CMpv`) to Swift. The bundled FFmpeg carries the gapless fixes in
`scripts/patches/ffmpeg/`.

## Context

Coda plays original formats ([ADR-0001](0001-lan-first-original-streams.md)) including FLAC, Opus,
MP3, AAC and Ogg Vorbis, and needs sample-exact gapless transitions and ReplayGain applied during
playback, from one engine that behaves the same for every format.

## Consequences

- Building from source needs the Homebrew dependencies in [Developing Coda](../development.md).
- Every change to bundled libraries is release-sensitive: the final transitive dependency closure,
  licence obligations and bundled notices are checked before release.
- Offline output harnesses (`scripts/check-gapless-output.py`, `scripts/check-replaygain-output.py`)
  verify the production bridge without a server.
