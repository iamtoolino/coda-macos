# ADR-0004 Sign releases with one stable local identity

## Decision

Normal and release builds on the maintainer's Mac are signed with one long-lived, self-issued
`Coda Local Development` identity. `scripts/package-release.sh` pins it by the fingerprint in an
untracked local file, refuses to package without it, rejects `CODA_SIGNING_IDENTITY` overrides and verifies that the app's designated
requirement references that certificate. Releases are not Developer ID signed or notarized.

## Context

macOS ties Keychain access and Local Network permission to the app's code signature. Ad-hoc or
changing signatures make users grant access again after every update. Developer ID signing needs a
paid Apple Developer Program membership.

## Consequences

- Users remove quarantine once after download ([Installing Coda](../install.md)).
- Changing the identity is a deliberate migration, because it resets users' Keychain and Local
  Network permissions.
- Strict nested signature validation runs before every release ([Releasing Coda](../releasing.md)).
