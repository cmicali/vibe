# Converting to FLAC (macOS only)

Convert > Convert to FLAC and the window body's right-click item re-encode the **current track** as FLAC beside it. This is the app's audio-file conversion path. Current-track-only is deliberate: a background row's conversion has no progress surface, and its swap has no playback state to preserve. The controller half, the playlist swap and undo UI settlement, is `Mac/MainWindow/Convert/AGENTS.md`.

`FLACConvertRules.h` holds the eligibility and naming rules. Only WAV and AIFF are eligible. The menu uses the extension until the scan supplies `metadata.fileType`. The converter calls `VibeEncodePCMToFLAC` in vibe-libs’ `media/Metadata`. It accepts floating-point and wide PCM as well as 16-bit and 24-bit sources. It refuses A-law, µ-law, and ADPCM WAVs, which the old encoder converted. Such a file still shows the menu item, and its conversion fails with `kAudioFileUnsupportedDataFormatError`. `FLACEncodeRoundTripTests` exercises the converter through placement in `VibeAudioTests`.

## Getting the output past the sandbox

`ENABLE_USER_SELECTED_FILES: readwrite` covers files the user opened, not a *new sibling* of one. The converter encodes into the container's tmp, then tries three rungs, cheapest first (`AudioFileConverter+Sandbox`):

1. **A plain move.** It works when the grant was a folder.
2. **A coordinated move against an `NSFilePresenter`** whose `primaryPresentedItemURL` is the source. It works for a single-file grant.
3. **An `NSSavePanel`** pre-filled with the folder and name. The chosen URL carries a write grant. The move can still fail.

`AppSettings.convertAsksWhereToSave` (Settings > Files) goes straight to the panel when a window exists. It is snapshotted at accept, like the delete toggle. Ask-mode also lifts the destination-exists refusal and its menu disable.

All three rungs move the file **on the converter queue, not main.** File coordination blocks until every other presenter relinquishes the URL, which is unbounded on an iCloud or network folder. A cross-volume destination turns even the panel's move into a full copy. Only the panel UI hops to main.

The panel rung refuses a selection that names the source itself, a symlink, case alias or hard link included, before its atomic replace. Its off-main `NSURL+FileIdentity` check compares current device/inode identity. Do not move that blocking check onto the panel callback. A WAV can arrive under a `.flac` name, and ask-mode permits replacing an existing file, so extension checks cannot guarantee the two URLs differ. The controller keeps a same-path guard before it creates an undo record or disposes either file.

**TRAP: the related-item rung's sandbox extension lives exactly as long as the presenter registration.** Unregistered after the move, the app can no longer *read* the file it just wrote, and the player's open fails. So successful presenters are kept for the session (`_relatedItemPresenters`).

**TRAP: inside the related-item coordination block, a handed URL other than the sibling path is a tracked older item**, such as a previously trashed `foo.flac`. Following it would file the new FLAC in the Trash. The accessor compares standardized paths and falls back to the intended destination.

That rung also needs the flac extension declared in `CFBundleDocumentTypes` with `NSIsRelatedItemType`, apart from the real "Audio Files" entry. `DocumentTypes.declaredTypes` skips related-item entries so the type is not claimed twice.

## Cancelling, Quit and the temp sweep

`cancelConversionWithCompletion:` sets a flag the encoder checks during encoding and verification. Cancellation removes the temp and returns `NSUserCancelledError`. The controller treats this like dismissing the save panel. Once placement starts, cancellation waits for placement to finish. Two callers can cancel.

- `AppDelegate.applicationShouldTerminate:`. A Quit mid-encode answers `NSTerminateLater`, cancels, and replies from the converter's completion, so the temp file is gone before the process exits.
- Convert > Cancel Conversion. It is the Convert to FLAC item itself, retitled and re-aimed at `MainPlayerController.cancelConversion:` by menu validation while `isConverting` (`Mac/Menu/AGENTS.md`). A click after the conversion settled reaches a no-op.

**TRAP: settlement and progress reach main through the run loop's block queue (`CFRunLoopPerformBlock`), never the main dispatch queue.** A Quit issued from a main-queue block waits for the cancel inside that block, where libdispatch never drains the main queue (`Mac/App/AGENTS.md`). Progress shares the queue, so no report lands after the settlement's sweep reset.

Settlement detaches the request's cancel waiters **before** calling its completion, then delivers them. A completion may accept another conversion and add its own waiter, which the old request must never consume.

A crash can leave `vibe-convert-<uuid>.flac` or the encoder’s `.convert-<uuid>/` folder in the container’s tmp. At launch the converter sweeps both on its queue before the first conversion.

## Tags, progress and disposal

The shared encoder copies portable tags and embedded pictures. It verifies the audio, tags, and pictures before it publishes the temp file. A failure stops placement and leaves the original alone. See vibe-libs’ `media/Metadata/AGENTS.md`.

Placement gets one final positive validation before success reaches the controller. It runs off main on the disposal queue (`playableFileAtURL:`): one `AudioFileHandle` open that decodes at least one frame. If the placed FLAC becomes unavailable in that gap, the source and playlist stay untouched. The placed path is kept and logged in full. A save-panel placement may have replaced a user file, so provenance is not authority to delete what is there now.

`progressHandler` reports progress for encoding and verification on main. It drives the waveform's sweep (vibe-libs' `waveform/WaveformStyles/AGENTS.md`, The convert sweep).

`trashSourceIfEnabled:convertedTo:` acts on Convert > Move Original to Trash After Conversion (also Settings > Files), off by default and **snapshotted when the conversion is accepted**. It trashes rather than unlinks, so it is undoable. It refuses when the output resolves to the source. A failure is logged and otherwise ignored. Its completion carries a `VibeTrashOutcome` apart from the optional Trash URL: a move with no returned location is still moved. **Who calls it, and when, is the controller's**, since the player holds the source open until the swap.

`trashItemAtURL:completion:` and `restoreTrashedItemAtURL:toURL:completion:` also serve the playlist's Move to Trash (`Mac/MainWindow/AGENTS.md`). The dispose queue runs at user-initiated QoS, because the user waits on every move.

`registerUndoForConversion:undoManager:swap:completion:` owns both directions of the file round trip on the window's `NSUndoManager`, using `VibeFLACConversionRecord`. The shell supplies only the row swap and UI settlement. The shared inverse restores the replacement from its Trash URL, verifies it, swaps, then trashes the retired file. Redo restores the FLAC rather than re-encoding, and re-trashes the source only when `sourceWasTrashed` says the conversion did. A disposal failure still commits a verified swap. A missing restore URL fails closed. A retired file already gone from its expected path makes the inverse a no-op, so an unrelated file now at that path is safe.

**TRAP: each invocation registers its opposite synchronously, before both the async move and the in-flight refusal.** Registered in an async completion, it lands on the wrong stack. Skipped on refusal, the popped action is lost. `isUndoRedoInFlight` is shared across all records and clears before settlement. `FLACDisposalRulesTests` drives the real manager and converter with held callbacks, failures included.

All disposal and verification run on their own serial dispose queue, not the converter queue, so an undo never waits out an encode. Completions land on main. Both moves run inside coordinated writes, because a FLAC placed by the related-item rung has a sandbox extension that rides the presenter's coordination. The restore's move refuses to overwrite. The verifier is positive: a destructive handoff needs proof that the file opened and carries audio.

**TRAP: menu validation must never stat the file system.** It runs on main on every menu open, and a stat on an unreachable network mount blocks until the mount times out. `validateConvertMenuItem:forTrack:` reads a cached FLAC-already-exists answer that each validation re-warms off main. The answer stays stale until its worker finishes. One check runs at a time, and only the newest waits behind it. A hung mount cannot pile them up. The conversion re-checks before writing. The Edit menu's undo items likewise read `NSUndoManager`'s stack alone.
