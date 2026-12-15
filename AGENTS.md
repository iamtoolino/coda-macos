# Coda development instructions

## Project character

- Coda is a focused native macOS 26 client for Navidrome and OpenSubsonic servers, built with
  SwiftUI/AppKit and an embedded libmpv. [docs/requirements.md](docs/requirements.md) says what it
  does; [docs/adr/](docs/adr/) records why it is built the way it is.
- Preserve its artwork-led dark UI, original streams, visible queue and native macOS behaviour.
  Prefer SwiftUI and AppKit constructs over custom infrastructure
  ([ADR-0005](docs/adr/0005-proportional-architecture.md)). Hand-rolled UI (NSViewRepresentable
  bridges, key or event monitors, custom button styles, measured layouts, polling timers) carries a
  one-line comment on why the native construct does not fit.
- Keep solutions proportional. Do not broaden a focused fix into a redesign without evidence of
  recurring bugs, duplicated policy, unclear ownership or real testing difficulty.

## Code hygiene

- Remove dead code a change leaves behind.
- Search for an existing helper before adding one, and extract a pattern repeated three or more
  times.
- Code comments and test names cite the `REQ`, `BP` or `ADR` id they implement.

## Documentation

- Follow the documentation rules in [docs/development.md](docs/development.md#documentation-rules):
  one owner per fact, current-state text rewritten in place, no dates or history notes.
- A behaviour change updates its owning document in the same commit.
- `README.md` stays a short introduction: what Coda is, current-release features, install,
  screenshots.
- `docs/` is also the public website root. Only product documentation belongs in this repository:
  no reviews, plans, proposals, research notes or local test tooling.

## Privacy and repository hygiene

- Never commit credentials, server addresses, hostnames, IP addresses, signing identities, personal
  paths, personal library data or reports derived from a user's library.
- Keep generated audits, benchmarks, profiling output and one-off analysis under `.build/` or a
  temporary directory.
- Before committing, inspect the staged filenames and diff. Treat unexpected CSV, JSON, log,
  database, cache, benchmark and report files as suspicious until their contents are verified.
- If sensitive data is found in Git history, stop, avoid printing it, and raise containment and
  history cleanup with the maintainer.

## Git workflow

- Coda has a single developer: commit directly to `main`; no pull requests unless asked.
- Do not commit broken, incomplete or unverified states.
- Preserve unrelated changes and never include them in a commit without permission.
- Publishing a GitHub release or a signed build needs the maintainer's explicit approval
  ([docs/releasing.md](docs/releasing.md)).

## Review priorities

- Architecture: look for one product rule implemented differently in several views (accent
  resolution, playback state, queue behaviour, navigation, window state, persistence, error
  handling). Prefer the smallest centralisation that prevents drift.
- Correctness: Swift concurrency and `MainActor` isolation, task cancellation, stale async results,
  playback and queue transitions, window and focus behaviour, persistence, credentials and Navidrome
  failure paths. Check empty libraries, odd artwork, multidisc albums, large queues, disconnected
  servers, inactive windows and rapid selection or playback changes.
- Performance: findings need a credible hot path, a measurement or a clear complexity issue.
  Calibrate network findings to [ADR-0001](docs/adr/0001-lan-first-original-streams.md) and
  [ADR-0003](docs/adr/0003-memory-only-artwork-cache.md).
- Security and packaging: signing, entitlements, Keychain access, bundled libraries and licence
  notices are release-sensitive ([ADR-0002](docs/adr/0002-embedded-libmpv-playback.md),
  [ADR-0004](docs/adr/0004-stable-local-signing-identity.md)). Verify signing outside the sandbox,
  because sandboxed Keychain queries can report zero identities.

## Verification

- Documentation-only changes: run `git diff --check` and verify referenced commands and paths.
- Code changes: `./scripts/build-app.sh` and `swift test`.
- Playback-engine changes: also run the offline output checks in
  [docs/development.md](docs/development.md). Use `--mpv-local-transition-test` only when the
  affected playback path warrants it.
- Automated tests do not judge visual quality. For visual changes, name the states and window sizes
  a person needs to look at.
- No mandatory coverage target, CI matrix, linter migration, module split or snapshot suite without
  a concrete payoff.
