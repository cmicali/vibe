# Convert to FLAC: the swap and its undo

`Mac/Convert/` is the engine and the file round trip. This category is what happens in the playlist when a conversion finishes and when it is undone. The controller is `../AGENTS.md`.

**The FLAC takes the rows its source occupied.** `didConvertTrack:toURL:error:completion:` resolves every row holding the source URL at completion. That includes duplicates that survived removal of the original row, and rows in a playlist that replaced the old one during encoding. No matching row means nothing changes, and the FLAC stays on disk. Every matching row is swapped. **Currency is the current row's, not the converted object's.** A same-URL duplicate made current mid-encode must not be swapped out from under the player. **The playlist entry is swapped before the replay** (`replayTrack:intent:`), so `didStartPlaying:`'s identity guard passes and the ordinary per-track refresh comes free. A parked successor on a swapped row is prefetched again, since the parked handle still holds the source.

**Each swapped row is a fresh `AudioTrack` from `replacementAtURL:`.** The swap makes it, and `VibePlaylist.replaceTracksMatchingTrack:usingBlock:` puts it in the row. A track's cache key includes its source path. The new row keeps the FLAC's waveform and metadata separate from the source's entries. The duration, the detected tempos, the chosen tempo, and the detected key carry across by hand, or the row blanks until the new decode lands.

**Disposing of the source is the last step, and the order is the point.** The converter preflights the placed FLAC. The controller swaps, then calls `trashSourceIfEnabled:convertedTo:completion:`. The swap is what stops the row and the player pointing at the file about to go. The source URL is read before the swap and pinned to a plain path (`../AGENTS.md`'s file-reference trap). The trash runs whether or not a row was found. An output at the source's own path is refused before the swap, so no undo action can have the same file on both sides.

**The disposal's completion makes the conversion undoable.** It registers a `VibeFLACConversionRecord` as "Convert to FLAC" on the window's `NSUndoManager`. The record holds each file's current location (`ExpectedPath`, `KnownTrashURL`, `UnknownTrashURL`). The move outcome decides whether the source was trashed, never the presence of a URL.

**One undo or redo may be in flight at a time.** `AudioFileConverter.isUndoRedoInFlight` feeds the controller's `fileMoveInFlight` gate (`../AGENTS.md`, Move to Trash). It disables both items and refuses the actions until the restore and trash chain settles. So rapid commands cannot interleave file moves against one mutable record. The converter owns the file round trip of undo and redo (`Mac/Convert/AGENTS.md`). The shell supplies `swapConvertedTrack:toURL:` and the completion. The completion refreshes state, reports a failure, reveals a stranded Trash item and consumes the debug settlement handler.

`AudioPlayer.getPlaybackIntent:forTrack:` captures the replay position and pause intent together on the player queue, including a seek made while the source is still Loading. A stopped or superseded row never starts playback.

Progress is the waveform's sweep. It is forwarded to `trackDisplay.setConvertSweepFraction:` **only while the converting track is `displayedTrack`**.
