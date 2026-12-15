# ADR-0005 Keep the architecture proportional to a single-developer app

## Decision

Coda prefers SwiftUI and AppKit constructs and small native integrations over custom
infrastructure. Shared product rules live in one small resolver or policy type that every view
uses, such as `AlbumSequenceResolver` for album grouping. New layers, protocols, modules or
dependency-injection frameworks are added only when several consumers, a substitution need or
recurring defects justify them.

## Context

Coda is a focused hobby app with one developer. Its main risk is the same product rule drifting
between views, not scale.

## Consequences

- Hand-rolled UI (bridges, event monitors, custom styles, measured layouts, timers) carries a
  one-line comment on why the native construct does not fit.
- There is no mandatory coverage target, CI matrix or snapshot suite; targeted regression tests
  protect the paths that broke before.
