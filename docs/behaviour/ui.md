# Interface behaviour

These rules hold on every page. Their sizes, type, colours and motion values are in the
[design language](design-language.md).

## BP-UI-1 Closing Now Playing

- Now Playing closes through its cover, Esc, Back, ⌘E or a step in the library. A click beside its
  content does nothing.
- It closes by itself when nothing is left to show: the queue has ended or is emptied, or the
  connection is lost.
- Back closes Now Playing first and leaves the page beneath it as it was.
- A step in the library changes the page beneath Now Playing without motion. Now Playing then fades
  out over the new page. Opening the search is such a step.

## BP-UI-2 Motion between pages

- The old page goes at once. The new one fades in and moves a short way into place.
- Opened pages and Forward arrive from the right, Back from the left. Sections follow the toolbar's
  order: Home, Artists, Albums.
- Steps in quick succession, such as a held key, show their page without motion.
- With Reduce Motion, pages only fade.
- A page keeps arriving while its content loads. The first results of a search fade in; later ones
  replace them at once.
- The toolbar, the playback controls and the queue stay still.
- Now Playing opens and closes in one motion: it and the page cross-fade while the queue column, if it
  is shown, slides out or in and the page widens or narrows with it. The player glides between the
  page's middle and its place beside Up Next, which fades with it. Without room for Up Next it only
  fades. Whichever is being shown takes clicks at once. Opened or closed again on the way, it turns round at
  once, and the queue column follows when it has come to rest.

## BP-UI-3 Exceptions to system controls

Coda uses the system's controls ([ADR-0006](../adr/0006-system-controls-first.md)). Each exception
is listed here, with its reason also beside the code.

| Element | Reason |
| --- | --- |
| Event monitor for a click below a list's rows | SwiftUI gives a list no such click, and it clears the selection as in the Finder |
| Tracking the list row under the pointer | a list hands a double-click its whole selection, not the row it hit |
| Passing Space from a list to the Playback menu | a list keeps the key for finding a row by typing; a button in a row still takes it first |
| Song rows in the search results | a system list can't stand in a page that scrolls as one with other sections |
| Hidden button for Esc | SwiftUI gives a view without the keyboard no Esc |
| Empty toolbar item without a connection | the title bar is lower without one, and the window's buttons would jump |
| Empty toolbar item over the queue, as wide as the room beside the buttons | with room for it the system shows the search as an open field, never as a magnifier |
| Width limit on the system's search field | SwiftUI has none, and the system makes the field wider than the queue once Now Playing has been open |
| Now Playing measured for its cover | no system container makes one view as large as the room the others leave |
| Playback capsule | the system has no transport bar; its buttons and volume slider are the system's |
| Seek line | a `Slider` moves in steps with each time update and draws no line this thin, and a continuous fill in SwiftUI redraws every frame |
| Play button with a menu | a system menu with a primary action draws its own grey bezel and takes neither the glass nor the accent |
| Rating stars | SwiftUI has no rating control, and AppKit's dims unset stars, which a grey accent makes hard to tell apart |
| Pie for an unfinished album | the system's circular gauge is a ring, and too large for a row or a cover's corner |
| Shelves that turn by pages | a sideways scroll view can stop in the middle of a cover, and it takes the trackpad swipe from Back and Forward |
| Page measured for its covers | a system grid with flexible columns stretches its gaps or cuts a row, and pages of covers need to know how many fit |
| Artists in lines of a stack | a jump far down the system's lazy grid with sections ends on an empty page |
| Filter field in Artists | it is the system's search field in a thin bridge, because SwiftUI's own search field goes to the toolbar, where Coda's search is |
| Genres that wrap | SwiftUI has no wrapping row; a small layout places the texts |
| Backdrop drawn with Core Animation | the system has no background made from a cover, and SwiftUI would blur it again on every step of a resize |
| Event monitor for the mouse's side buttons and the trackpad swipe | SwiftUI has no Back or Forward gesture |
| Event monitor for input before Now Playing opens by itself | macOS does not report idle time inside a window |
| Window occlusion observer | SwiftUI does not report a fully covered window |

## BP-UI-4 Playback controls

- The controls stand at the page's foot while the queue has songs, also after its last song has
  ended.
- The seek line follows the song while it sounds and waits while the stream stalls. A click or drag
  seeks on release. A drag that outlasts its song does nothing.
- The cover and the song's name open Now Playing.
- The speaker shows the volume in the song's place. It closes with Esc, the speaker, or three
  seconds after its last use with the pointer elsewhere. With VoiceOver on it stays open. Moving
  the volume unmutes. A change of the volume redraws only what shows it.
- A song that can't be played is named above the controls until it is tried again. Another failure
  shows its message for a few seconds. Neither moves the page.

## BP-UI-5 Menus

- Album: Play, Play Next, Add to Queue, Rating, Favourite, Show Artist. Favourite is a switch.
- Artist: Play, Play Newest, Shuffle, Play Next, Add to Queue, Show Artist. The button on the page
  adds Play Best Rated. Play Newest is left out for an artist with one album. Various Artists has
  only Show Artist. An artist plays the albums of their own in the page's order, without
  appearances.
- Playlist: Play, Play Next, Add to Queue. The button on its page adds Shuffle.
- Song: Play, Play Next, Add to Queue, Show Album, Show Artist. With several songs selected the menu
  acts on all of them; Play starts with the first. Show Album and Show Artist need songs that share
  one.
- In the queue and in Up Next a song has Play Now, Play Next, Show Album, Show Artist and Remove
  from Queue. An album's header has Play Album Now, Show Album, Show Artist and Remove Album from
  Queue. A disc has Remove Disc from Queue.
- A menu leaves out what its page already shows: the album page has no Rating, no Favourite and no
  Show Album, an artist's page no Show Artist for that artist.
- Play Next puts songs after the current one. Without a current song they go to the queue's end.
- Library ▸ Favourite acts on the current song's album in Now Playing, else on the open album page's.

## BP-UI-6 Album page

- The button plays the album. It reads Resume and the saved song's place when the album was left
  unfinished (BP-AR-1), Pause while a song of the album plays, and Resume while one is paused. It
  doesn't change its width between Play, Pause and Resume.
- Its menu always offers Play Next and Add to Queue for the whole album, and Play from Start when
  the button does something else.
- A double-click or Return plays the album from that song.
- A click on a star rates; a click on the rating's own star clears it.
- The heart after the stars marks the album as a favourite, and a click on a filled heart removes the
  mark. It stands wherever an album's stars can be clicked, and nowhere else.
- Last played, added, label, format, edition and genres show only when the server sends them. The
  format shows only when all songs share it.
- Previous Album and Next Album step through the artist's own albums, in the order of the artist's
  page, in this page's place. Back still
  leads to where the album was opened from.

## BP-UI-7 Marks on album covers

- In lists, covers of 64 points and more carry the rating at the top right, when there is one and View ▸ Show
  Album Rating Badges is on.
- At the bottom left the playing album shows the playing indicator. Home's Recently Played and artist
  pages mark an unfinished album there with a pie of how far it got.
- When the pointer rests on a cover, ▶ takes that corner. It resumes an album marked with a pie (BP-AR-1) and plays
  any other from its start.
- Covers carry no heart.
- Smaller covers carry no marks. Where they can be played, the whole cover dims and shows ▶
  when the pointer rests on it or its row.
- A pointer that only passes changes nothing on a cover or in a heading.

## BP-UI-8 Artist page

- Releases stand in sections, each from the server's release type. Albums without a year come last
  in either order.
- Appearances are albums by others with a song by the artist. They appear once found, below the
  artist's own.
- The order button turns all sections, and Coda remembers it.
- The button plays the artist's own albums in the order shown. It pauses and resumes while a song of
  one of them is the current one.
- Various Artists lists everything as compilations and can't be played or dragged as a whole.

## BP-UI-9 Playlist page

- A double-click, Return or ▶ plays the playlist from that song.
- A song that is on the playlist twice shows the indicator on the row that plays.

## BP-UI-10 Home

- The big cover is the album played last, the wall beside it the ones before. Neither shows the
  playing album, which the queue and the playback controls show already.
- Covers without text are named in their section's heading line while the pointer rests on them:
  Recently Played with the last play and an unfinished album's song, Favourites with artist and year.
- Favourites has the newest mark first and keeps the playing album. An album leaves it at once when
  its mark is removed, and comes first once a new mark is saved.
- A shelf without content is left out.
- A list the server can't answer leaves the others as they are.

## BP-UI-11 Artists and Albums

- Artists starts with the artists of the albums played last, without compilations. The gaps in their
  row grow until one more artist fits. All artists follow by name under their letters. Articles such
  as "The" don't count, and names that don't start with A to Z come last.
- Letters typed in Artists go to the first name that starts with them. Within a second of a letter,
  Space belongs to the name and doesn't pause. The filter finds them
  anywhere in a name, without regard to accents.
- Albums remembers its sort. The server orders the albums, and the headings name the date, year,
  rating or letter of that order. Favourites has no headings.
- Recently Added stands under "This week", which starts on Monday, "Earlier in" the current month, the
  year's other months, then whole years. Recently Played has "Today" and "Yesterday" before these.
- Top Rated lists rated albums only.
- Home, Artists and Albums read again after ⌘R, after a play that changes them, and when Coda comes
  to the front after the server has scanned its music.

## BP-UI-12 Search

- The search is a magnifier in the toolbar. It opens as a field as wide as the queue, whose button
  steps aside to the left.
- The results come over the current page while text is in the field, from the first letter. Clearing
  the field brings that page back; a page opened from the results stays.
- Typing on a page opened from the results goes back to them. Leaving them with Back or for another
  section empties the field.
- Esc on the results, or on all results of one kind, ends the search.
- A single letter finds artists only, because the server searches from two letters on.
- Return opens an artist or album with exactly that name, else the first artist, album or song's
  album. Case and accents don't count.
- Exact matches are in the accent.
- A double-click, Return or ▶ on a song plays its album from that song.
- Show All lists every match of one kind.

## BP-UI-13 Now Playing and Up Next

- Now Playing takes the whole window. The queue column and the controls at the page's foot step aside
  and come back as they were. The toolbar stays and gains the speaker beside
  the queue's button. A click on it slides the volume in on its left, in the same glass, and no other
  button moves. Show Queue goes back to the library with the column open.
- It opens with ⌘E or from the controls (BP-UI-4), and by itself after a minute without input while
  music plays, or 15 seconds after another app comes to the front. View ▸ Automatically Show Now
  Playing turns that off. BP-UI-1 says how it closes.
- The player stands on the left, Up Next on the right. Without room for both the player stands alone,
  with the album and its year after the artist and without stars and heart. The menus still rate and mark
  the album.
- Up Next lists what plays, with the songs already played:
  - a playlist, from when it is started until another queue starts or songs are added after its end.
    It keeps its name through other edits;
  - else the album, when at least three of its songs stand together in the queue (BP-QG-1), with its
    year, stars and heart;
  - else the songs up to the albums before and after.
- Up Next's songs take the queue's clicks, menus, keys and drags (BP-QG-2). A drop on the list lands
  where the line shows, and below the last song before whatever follows in the queue. A drop elsewhere
  in Now Playing plays next.
- The list scrolls to the current song when the song changes, unless songs are selected.
- The first three times, a hint over the cover says how to go back.

## BP-UI-14 Connection, messages and empty states

- Without a connection the window shows only the sign-in form, the connecting message or Can't Connect:
  no toolbar items, search, queue or playback controls.
- Can't Connect stands for a saved login whose server doesn't answer (REQ-SRV-5). Try Again, also ⌘R,
  asks at once. Edit Login ends the retries and opens the form with the login filled in. A login just
  typed stays in the form, with the reason under its fields.
- A page shows at once what is known of it. A spinner appears after half a second, and only with
  nothing to draw.
- A page that can't load says so with Try Again. A page with content keeps it.
- A rating, favourite or playlist that can't be saved gets one alert named after the action, with the
  reason, OK and Try Again.
- Save Queue as Playlist suggests the albums' names. Before it replaces a playlist of that name it
  asks.
- Coda Status shows the connection, what plays and the build. Reconnect asks the server again with the
  login in use. Sign Out asks first, because the queue goes with it, and is there also while the
  server doesn't answer. Copy Diagnostics leaves out addresses, names and songs.
