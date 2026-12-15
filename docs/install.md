# Installing Coda

## Requirements

- macOS 26 or newer on an Apple silicon Mac.
- A Navidrome server or compatible OpenSubsonic implementation.
- Network access to that server; HTTPS is recommended outside a trusted network. macOS allows plain
  http only to IP addresses, short names and `.local` names; any other name needs https.

## Install a release

Download the macOS arm64 ZIP from the latest GitHub release, extract `Coda.app`, and move it to
`/Applications`. Each release also carries a `.sha256` file; check the download with:

```sh
shasum -a 256 -c Coda-X.Y.Z-macOS-arm64.zip.sha256
```

The app is not notarized. After reviewing the source, remove macOS quarantine from the installed
app with:

```sh
xattr -dr com.apple.quarantine /Applications/Coda.app
```

On first launch, enter the server address, username and password. Release builds keep the login in
the Keychain. macOS asks for Local Network access when the server is on the local network.

To build Coda yourself instead, follow [Developing Coda](development.md).

For faster covers on large libraries, see
[Optional Navidrome artwork cache tuning](artwork-performance.md).
