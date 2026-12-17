# ADR-0008 Keep this Mac's queue on this Mac

## Decision

Coda keeps its own queue in one file, `~/Library/Application Support/Coda/Queue.json`, and puts it
back when it connects. The server's saved queue is for handing over between clients.

| At connecting, with an empty player | Coda shows | Offer |
| --- | --- | --- |
| the file has a queue of this account | that queue, paused at its place | the server's, if another client saved it |
| no file, the server's queue is this Mac's | the server's queue, paused at its place | none |
| no file, the server's queue is another client's | an empty queue | the server's |

- After a lost connection the queue in the player stays. Signing in to another account clears it.
  Another client's queue replaces it only with Continue.
- A queue that was put back, from the file or the server, is not saved to the server until the user
  plays or edits it, so it never writes over another client's queue by itself.
- Quitting saves to the server only while playing, or when the last pause or edit is not saved there
  yet. A Coda left paused never writes over a queue another client saved meanwhile.
- Connecting again to the same account while playing goes on saving to the server.
- When the server can't be asked, the next answer counts as the first.
- The file is written when the queue, the current song or playing changes, every 15 seconds while
  playing and before Coda quits, whoever saved the server's queue last.
- It holds what the list shows and playing needs: the songs' ids, names and gains, the current song,
  its place and the playlist's name. Stream and cover addresses carry the login and are made again.
  The account is a digest.
- Clear Queue and Sign Out delete it. A finished queue is kept and starts from its first song.
- Undo Clear Queue belongs to the playback window, also when Clear Queue is chosen with Coda Status in
  front. It goes with signing out and with any other login, because the songs' addresses carry the
  login. Connecting again with the same login keeps it.
- Not Now is kept in Coda's settings as one digest of the account and the declined queue. Signing out
  deletes it.

## Context

The server keeps one queue per user. Once another client saves its own, this Mac's is gone there,
and a Mac that relies on the server starts empty. A queue that is played to its end is saved as an
empty one, so that no other client offers it.

No time decides between queues: the clocks of clients and server differ, and the file is never
older than what this Mac sent.

## Consequences

- An unreachable server or a quick quit can't lose the queue. A crash loses at most 15 seconds of
  the place in a song.
- Changes to the library, such as a new title, show in a restored queue only once its songs are
  added again. A song that is gone from the server says so when it is played.
- There is one file, as there is one login. The first queue of another account replaces it.
