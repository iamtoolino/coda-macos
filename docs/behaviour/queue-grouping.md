# Queue and playlist presentation

The queue and playlists use the same grouping rules. Each view draws and edits its own rows.

## BP-QG-1 Grouping rules

- Preserve the supplied order. Grouping never sorts, deduplicates, or moves tracks.
- Group contiguous tracks with the same non-empty server album ID. IDs are whitespace-trimmed
  and otherwise compared exactly; each list belongs to one server session.
- Partial albums, out-of-order track numbers, multidisc albums, and duplicate songs can share
  a group. Adding the same album twice consecutively produces one combined group.
- Intervening music splits groups. Moving or removing it may reunite neighbouring groups.
- Missing or blank album IDs always produce separate singleton groups. Do not guess from titles,
  artists, artwork, or insertion history.
- Never join the end of the list to its beginning for repeat playback.

Which groups show as an album differs by list: in the queue three songs or more, on playlists two.
ReplayGain and album resume count from two songs, whatever the list shows.

## BP-QG-2 The queue's list

The queue is a system list; the system draws selection, the insertion line and the scroll bars.

- An album's header and a disc heading are rows of their own and stand for all their songs, repeated
  copies included: a click selects them, a drag moves them, and their menus act on them. A header
  shows selected exactly while all its songs are.
- A disc heading covers the contiguous songs beneath it. If a repeated album has two Disc 1
  sections, their actions and lengths stay separate.
- Double-click, or Return with one song selected, plays. A double-click on a header does nothing.
- A drop goes before the next song that isn't being dragged.
- Songs dragged from a list arrive in that list's order, whichever was grabbed.
- The current song moves to the middle when the column appears, when another queue takes its place and
  with Go to Current Song, never on a song change.

`AlbumSequenceResolver` owns album identity, neighbouring-track context and contiguous group ranges.
It accepts metadata directly; a playlist does not need stream URLs or synthetic queue entries to use
it. The queue also supplies explicit continuation intent for album resume, which changes neither
grouping nor ReplayGain's adjacency rule. `TrackListPresentation` adapts the ranges to queue entries
and playlist songs, and `QueueRows` turns the queue's groups into rows and maps selected rows to
songs. Order and edits belong to `PlayerController`; presentation never writes back a regrouped or
sorted queue.

## BP-QG-3 Row layout

The current track's indicator shows sound waves while playing and none while paused, in the queue,
on playlists and on album pages.

In the queue:

- An album's header has a 44-point cover, the album, and "artist · year · length".
- Its songs show number, title and length; a compilation's songs also name their artist. A disc
  heading shows only for albums with several discs or disc titles.
- Other songs show a 30-point cover, title, "artist · album" and length.
- The current song's title takes the accent, and the indicator stands in the number's place, or
  before the title where there is no number. A selected row uses the selection's own text colour.

On playlists, standalone rows show a 44-point cover with the indicator over it, title, track artist
and length, without an album header, disc heading or original track number.

An album header shows the album's own release year once the album's data is known, and no year before
that; a track's year is never used. Moving or removing tracks updates the layout immediately as groups
split or reunite.

Presentation follows the current list immediately. ReplayGain and album-resume eligibility use
the playback occurrence snapshot instead: editing neighbours must not retroactively change an
already-started song's gain or bookmark eligibility.

## BP-QG-4 Verification

Automated checks cover group boundaries, missing IDs, partial and repeated albums, duplicate songs,
split and reunion after movement, disc sections, the queue's rows, what a selection of rows stands
for, and where a drop goes.

For UI verification, show the queue in a normal-width window and at the minimum width. Check repeated
album additions, selecting songs and headers, dragging a song out and back, disc selection and removal,
drops at group boundaries, Go to Current Song, restoration, and first clicks in an inactive window.
Compare playlists, including standalone rows with long titles, missing artwork, playing and paused
playback, and selection. Automated tests do not verify SwiftUI geometry or native drag sessions.
