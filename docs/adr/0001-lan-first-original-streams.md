# ADR-0001 Stream original audio, sized for a LAN desktop player

## Decision

Coda streams original, usually lossless, audio and requests original or high-resolution artwork.
It does not ask the server to transcode audio. A few extra megabytes of transfer are acceptable when
they keep behaviour simpler or avoid server-side transformation.

## Context

Coda is a desktop player whose server is usually on the same network. Bandwidth is rarely the
constraint; playback quality, gapless transitions ([REQ-PLAY-2](../requirements.md)) and sharp
artwork on Retina displays are.

## Consequences

- Remote use still works but is not optimised for metered or slow connections.
- Small duplicate artwork transfers are not treated as performance defects without a measured,
  user-visible cost.
- Privacy and security rules apply regardless of network ([REQ-PRIV-1](../requirements.md)), and
  resource use stays bounded.
