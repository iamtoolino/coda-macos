# ADR-0007 Give every colour that comes from a cover one owner

## Decision

`ThemeModel` decides every colour that comes from a cover, and prepares the pictures that go with
it: the blurred backdrop and Now Playing's cover. Views read the page's, the window's or Now
Playing's theme by role, such as fill or text. They never pick or derive an accent;
Home's big cover asks the theme for its own glow colour.

`CoverThemes` makes a cover's theme once, from its small rendition, and keeps it in memory by cover
id. The rules are in [colours](../behaviour/colours.md).

## Context

A cover colours many parts of the window, and covers arrive late, fail or are replaced. When
several places each pick an accent, one cover can give two colours, parts of the window change at
different times, and a late or failed answer stays on screen.

## Consequences

- A new coloured part reads a role from the theme. A new rule about which accent applies goes into
  `ThemeModel`.
- The model follows the session, the player and the navigation, not views, so closing a window or
  changing a page can't leave old colours behind.
- A cover that could not be loaded is kept as "no answer", never as a colour.
