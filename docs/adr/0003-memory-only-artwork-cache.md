# ADR-0003 Cache artwork in memory only

## Decision

Coda caches artwork in bounded memory caches that are discarded when it quits. It does not persist
artwork responses to disk. Navidrome's own transformed-image cache provides persistence across
launches ([Optional Navidrome artwork cache tuning](../artwork-performance.md) explains how to size it).

## Context

OpenSubsonic artwork requests carry authentication values in their URLs. A persistent URL cache
could write those values, or the server address, to disk ([REQ-PRIV-2](../requirements.md)).

## Consequences

- Covers load from the server again after each launch.
- A persistent client cache is reconsidered only with a measured need and a design that keeps
  credential-bearing request metadata off disk.
