# Architecture decisions

Each decision is one file named `<nnnn>-<slug>.md` and cited as `ADR-<nnnn>`. A decision describes
the current choice, the context that drives it and its consequences. When a decision changes, its
file is rewritten to the new choice; a dropped decision's file is removed and its number is not
reused.

| ADR | Decision |
| --- | --- |
| [ADR-0001](0001-lan-first-original-streams.md) | Stream original audio, sized for a LAN desktop player |
| [ADR-0002](0002-embedded-libmpv-playback.md) | Play through an embedded libmpv with patched FFmpeg |
| [ADR-0003](0003-memory-only-artwork-cache.md) | Cache artwork in memory only |
| [ADR-0004](0004-stable-local-signing-identity.md) | Sign releases with one stable local identity |
| [ADR-0005](0005-proportional-architecture.md) | Keep the architecture proportional to a single-developer app |
| [ADR-0006](0006-system-controls-first.md) | Use system controls first, and set up the window with SwiftUI only |
| [ADR-0007](0007-one-owner-for-cover-colours.md) | Give every colour that comes from a cover one owner |
| [ADR-0008](0008-own-queue-on-disk.md) | Keep this Mac's queue on this Mac |
