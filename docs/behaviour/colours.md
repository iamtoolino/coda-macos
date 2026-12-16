# Colours from covers

Two colours are never mixed. The app accent, a graphite set in the asset catalog, marks selection,
focus and default buttons. The album accent comes from a cover.

## BP-COL-1 Which accent applies

- An album page uses its cover's accent, an artist's page its picture's. Every other page uses the
  playing album's.
- The backdrop, the queue and the playback controls use the page's accent, so a window never shows
  two. While Now Playing is open, they use the playing album's.
- The accent is Coda's teal without a connection, on the page of an album or artist without a
  picture, and on the other pages while nothing plays.
- A cover has one colour everywhere. It is picked from the cover's small rendition.
- New colours appear together, in one cross-fade, once the cover, the backdrop and the palette are
  ready. Until then the old ones stay. The window never passes through teal between two albums.
- A cover that can't be loaded gives teal and is asked for again at the next song and the next
  connection. Refreshing an album reads its cover and colours again; if that fails, the ones shown
  stay.
- An answer for a song or page that is gone is dropped.

## BP-COL-2 Palette

The accent picked from a cover is rounded to 8 bits per channel and has a kind: chromatic, tinted
neutral, neutral, or brand for Coda's teal. Colour and kind alone decide the palette. Lightness (L)
and chroma (C) are OKLCH values and the hue is kept. A colour outside sRGB loses chroma in steps of
0.002 until it fits. Results are rounded to 8 bits, half to even.

| Colour | Used for | Chromatic, brand | Tinted neutral, neutral |
| --- | --- | --- | --- |
| Fill | fills and symbols | L between 0.62 and 0.70, C at most 0.13 | L 0.88, C at most 0.10 |
| Text | text in the accent | L 0.75, C 1.1 × the fill's, at most 0.11 | L 0.77, C at most 0.12 |

- **On a fill:** white. When the relative luminance is above 0.46, the fill at 18 % brightness
  instead. The luminance is the picked colour's, or a grey cover's fill's.
- **Text** has a contrast of at least 7 : 1 on the window's base, `#090B0D`.
- **Backdrop:** the picked colour in HSB, hue kept, with a strength that scales the glows. A
  chromatic colour with a saturation under 0.12 counts as neutral here.

| Kind | Saturation at most | Brightness | Strength |
| --- | --- | --- | --- |
| Chromatic, brand | 0.55 | between 0.50 and 0.70 | 1, or 0.6 when the brightness was under 0.25 |
| Tinted neutral | 0.22 | 0.60 | 0.7 |
| Neutral | 0.04 | 0.60 | 0.5 |

- **Glass of the playback controls:** the fill's hue in HSB, saturation at most 0.14, brightness
  0.12.

The tests hold a table of exact results. Change the numbers and the table together.

## BP-COL-3 Backdrop

One backdrop lies behind the page, the queue and the toolbar: the blurred cover, two glows in the
backdrop colour and a shade. Under Now Playing the cover is twice as strong.
