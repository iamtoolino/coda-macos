# Releasing Coda

Coda releases are built locally from an annotated version tag and published as a macOS arm64 ZIP
with a separate SHA-256 checksum. Publishing is intentionally a separate approval step from release
preparation and packaging.

## Prerequisites

- A clean `main` checkout containing every intended release commit.
- The version in `Support/Info.plist` set to the release version.
- Xcode Command Line Tools, Swift, and the dependencies listed in [Developing Coda](development.md).
- The long-lived `Coda Local Development` code-signing identity in the login keychain, matching
  the [release signing fingerprint](#release-signing-fingerprint) (see [ADR-0004](adr/0004-stable-local-signing-identity.md)).
- An authenticated GitHub CLI session for the final publish step.

The public build is not Developer ID signed or notarized. The local development identity keeps the
signature stable across Coda releases. `scripts/package-release.sh` refuses to package a public
release when that exact identity is unavailable instead of silently falling back to ad-hoc signing.
It also rejects `CODA_SIGNING_IDENTITY` overrides and verifies that the finished app's designated
requirement references the expected certificate. Changing the public release identity is a
separately reviewed migration because it changes Coda's Keychain and Local Network privacy identity.

### Release signing fingerprint

`scripts/package-release.sh` reads the identity's SHA-1 fingerprint from
`Support/release-signing-fingerprint`, which Git ignores and which must never be committed. The file
holds the 40 hexadecimal digits and nothing else. To create it on a new checkout, take the digits
that this command prints before `Coda Local Development` and compare them with a published release
(`codesign -d -r- Coda.app` prints the same digits as `certificate root`):

```sh
security find-identity -v -p codesigning
```

## 1. Prepare the release commit

1. Confirm the latest public GitHub release and select the next version.
2. Review the commits and user-facing changes since the previous tag.
3. Update `CFBundleShortVersionString` in `Support/Info.plist`.
4. Add the release's notes at the top of `docs/release-notes.md` under `## Coda X.Y.Z`, and draft
   a short manual verification checklist. The GitHub release body uses the same notes without
   that heading, because GitHub shows the release title separately; it starts with
   `## What's new` (or `## Fixes` for a fixes-only release).
5. Run the candidate checks:

   ```sh
   ./scripts/build-libmpv.sh
   swift test
   ./scripts/build-app.sh release
   ```

6. Inspect the diff and commit the version preparation. Do not tag a dirty or unverified tree.

## 2. Verify the app manually

Use the release build as a normal player before tagging. Concentrate on behavior automation cannot
judge reliably:

- Sign in, reconnect, and sign out.
- Start playback, seek, pause, resume, skip, and allow a track to finish naturally.
- Confirm gapless queue transitions and queue restoration.
- While paused in Now Playing, receive a new remote queue with Home previously scrolled down
  (also test album detail opened from Home). Home should be positioned at the handoff card before
  Now Playing fades away, without visible scrolling. Ordinary Home navigation retains its position.
- Exercise selection, reordering, removal, and saving the queue as a playlist.
- Browse Home, Search, Artists, Albums, Playlists, album detail, and Now Playing.
- Enter Search with a mouse click and Command-F, including from Now Playing and
  while already in Search. Type without clicking the field; it should receive input.
  Returning from a search result should refocus the retained query.
- In Now Playing, switch between albums with different colors and ratings without moving the
  pointer over the background. The background should update with the cover; only changed star
  fills should fade. If rating metadata takes more than 500 ms, stars hide until it arrives while
  the label stays visible. A loaded, unrated album shows five empty stars.
- Check ratings, artwork changes, window resizing, inactive-window appearance, and keyboard/media
  shortcuts.

## 3. Tag and package

After the release commit and manual verification are approved, create an annotated local tag:

```sh
git tag -a v2.0.0 -m "Coda 2.0.0"
```

Run the packaging script with the matching version:

```sh
./scripts/package-release.sh 2.0.0
```

The script requires a clean tree and an annotated `vX.Y.Z` tag pointing to `HEAD`. It reruns the
tests and release build, then verifies:

- source version, embedded Git commit, and exact tag;
- release configuration and arm64 architecture;
- strict nested code signatures and the pinned release signing identity and designated requirement;
- release entitlements and bundled license materials through `build-app.sh`;
- ZIP integrity and SHA-256 checksum.

Artifacts are written under `.build/releases/vX.Y.Z/`:

```text
Coda-X.Y.Z-macOS-arm64.zip
Coda-X.Y.Z-macOS-arm64.zip.sha256
```

Existing artifacts are never overwritten automatically.

## 4. Publish after explicit approval

Review the tag, release notes, artifact names, and checksum before changing GitHub:

```sh
git status --short --branch
git show --no-patch v2.0.0
shasum -a 256 -c .build/releases/v2.0.0/Coda-2.0.0-macOS-arm64.zip.sha256
```

Push the verified commit and tag:

```sh
git push origin main
git push origin v2.0.0
```

Create the GitHub release using the reviewed notes and both assets:

```sh
gh release create v2.0.0 \
  --repo iamtoolino/coda-macos \
  --title "Coda 2.0.0" \
  --notes-file .build/release-notes-v2.0.0.md \
  .build/releases/v2.0.0/Coda-2.0.0-macOS-arm64.zip \
  .build/releases/v2.0.0/Coda-2.0.0-macOS-arm64.zip.sha256
```

Finally, open the public release, confirm both downloads are present, and verify that GitHub marks
it as the latest non-prerelease release.
