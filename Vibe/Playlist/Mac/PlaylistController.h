//
//  PlaylistController.h
//  Vibe
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

#import "AudioTrack.h"
#import "RepeatMode.h"
#import "AudioPlayer.h"
#import "EqualizerLevelSource.h"

@class PlaylistTableView;

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistController : NSObject <NSTableViewDataSource, NSTableViewDelegate>

@property NSUInteger currentIndex;

@property (weak) AudioPlayer *audioPlayer;

// Handed to every row's EqualizerIndicatorView.
@property (weak, nullable) id<EqualizerLevelSource> levelSource;
// Shell-owned inputs. equalizerSurfaceVisible is the window-level gate; the
// controller ANDs it with the row's real intersection with the scroll clip.
@property (nonatomic) BOOL equalizerAudioOutputActive;
@property (nonatomic) BOOL equalizerSurfaceVisible;
// Attaching also wires double-click, the drag masks and the row menu.
@property (weak) PlaylistTableView *tableView;

// Fires at play submission to refresh the header before the open settles.
// didBeginLoading may arrive later or never fire for a fast open.
// Every start, parked or not, raises it.
@property (nonatomic, copy, nullable) void (^playWillStartHandler)(void);

// The mac's one current-index funnel: every play, skip, gapless advance and
// replacement, never a structural edit. For work that follows the cursor —
// the metadata sweep's cloud-lane ranking — not row repainting.
@property (nonatomic, copy, nullable) void (^currentIndexDidChangeHandler)(void);

// Fires once per completed move — drag, undo or redo — with model, table and
// cursor final: the shell's one reorder follow-up (undo registration,
// successor re-park, neighborhood, transport UI).
@property (nonatomic, copy, nullable) void (^playlistOrderDidChangeHandler)(NSIndexSet *sourceIndexes, NSIndexSet *destinationIndexes);

// Stamps the shell's removal- and reorder-undo registrations. Bumped by any
// replacement or clear, with no call-site discipline. In-place edits leave
// it: NSUndoManager is LIFO, so a stamped registration runs only after every
// later edit is unwound, restoring its coordinates.
@property (nonatomic, readonly) NSUInteger structureGeneration;

// YES while Move to Trash moves files (the shell sets it). The rows a pending
// undo will put back are absent, so a reorder or removal now would shift the
// rows every older undo registration names. Drops and the row menu's
// removals refuse while it is set.
@property (nonatomic) BOOL structureEditsHeld;

// A row-menu removal of exact objects; the shell removes them and owns the
// transport consequences. With trashFiles, it is Move to Trash: every row of
// each object's file goes, and the files follow to the Trash.
@property (nonatomic, copy, nullable) void (^removeTracksRequestHandler)(NSArray<AudioTrack *> *tracks, BOOL trashFiles);

// Fills a Tempo menu for track: Automatic with its tempo, its half and its
// double, then the other detected tempos, likeliest first. Each item's
// representedObject is its tempo, 0 for Automatic. NO, and empty, when the
// track has no tempo. The row menu and the header's readout share it.
+ (BOOL)fillTempoMenu:(NSMenu *)menu forTrack:(nullable AudioTrack *)track target:(id)target action:(SEL)action;

// A row-menu tempo pick for one row, 0 for Automatic. The shell stamps it on
// every row sounding that window and refreshes what reads the tempo.
@property (nonatomic, copy, nullable) void (^chooseTempoRequestHandler)(AudioTrack *track, float bpm);

- (NSArray<AudioTrack *> *)playlist;

// nil when out of range. No copy: for one-off main-thread reads; hold
// playlist across async work.
- (AudioTrack * _Nullable)trackAtIndex:(NSUInteger)index;

- (instancetype)initWithAudioPlayer:(AudioPlayer *)player;

- (void)play;

// Replaces the list and lands the cursor on index (NSNotFound or out of
// range: the model's choice, row 0 or shuffle's random first), then scrolls it
// into view. Opens nothing: the shell follows with play or playStartPaused:.
- (void)loadTracks:(NSArray<AudioTrack *> *)tracks selectingIndex:(NSUInteger)index;

// The row-start funnel. A parked start opens at zero and waits for resume.
// The shell submits position-preserving replays directly to the player.
- (void)playStartPaused:(BOOL)startPaused;

// Adds tracks to the end without touching playback or currentIndex.
- (void)append:(NSArray<AudioTrack *> *)tracks;

// Does not touch the player: the caller stops playback.
- (void)clear;

- (BOOL)next;

- (BOOL)previous;

// VibePlaylist's transport modes, pushed in by the shell's end-of-track apply.
- (void)setRepeatMode:(VibeRepeatMode)repeatMode shuffleEnabled:(BOOL)shuffleEnabled
        pauseAtTrackEnd:(BOOL)pauseAtTrackEnd;

// VibePlaylist's: what follows a track that plays out, or nil to park.
- (nullable AudioTrack *)trackEndSuccessor;

// VibePlaylist's metadata neighborhood, in play order.
- (NSArray<AudioTrack *> *)neighborhoodTracks;

// The track end's advance: moves to trackEndSuccessor and plays it, as next
// does. NO, changing nothing, when there is none.
- (BOOL)advanceAtTrackEnd;

// The gapless advance's bookkeeping: the player has already spliced into the
// next track. Success scrolls without starting a play; a stale boundary
// changes nothing.
- (BOOL)advanceFromTrack:(AudioTrack *)finishedTrack toTrack:(AudioTrack *)startedTrack;

- (nullable AudioTrack *)forwardTrackAfterRemovingTracksAtIndexes:(NSIndexSet *)indexes;

// The single source of truth for the playlist boundary.
- (BOOL)hasNextTrack;
- (BOOL)hasPreviousTrack;

- (AudioTrack * _Nullable)currentTrack;
- (NSUInteger)count;

- (NSInteger)getIndexForTrack:(nullable AudioTrack *)track;

// The convert swap: every row still holding this file gets the fresh
// AudioTrack `replacement` makes from it. Playback is untouched. The shell
// restarts a replaced playing row.
- (NSIndexSet *)replaceTracksMatchingTrack:(AudioTrack *)track
                                usingBlock:(AudioTrack *(NS_NOESCAPE ^)(AudioTrack *outgoing))replacement;

// The model mutation alone (VibePlaylist.h): call it ONLY from the shell's removal
// funnel. A user gesture goes through removeTracksRequestHandler.
- (NSArray<AudioTrack *> * _Nullable)removeTracksAtIndexes:(NSIndexSet *)indexes;

// The model mutation alone: call it ONLY from the shell's removal undo.
- (void)insertTracks:(NSArray<AudioTrack *> *)tracks atIndexes:(NSIndexSet *)indexes;

// For the shell's reorder undo alone; the drag lands through acceptDrop. The
// observer re-raises playlistOrderDidChangeHandler, which re-registers the
// opposite direction.
- (BOOL)moveTracksAtIndexes:(NSIndexSet *)sourceIndexes toIndexes:(NSIndexSet *)destinationIndexes;

// The selection, not the playing row, filtered to the model's range.
- (NSIndexSet *)selectedRows;

// The topmost selected row, or -1.
- (NSInteger)selectedRow;

// In row order.
- (NSArray<AudioTrack *> *)selectedTracks;

// The live rows the exact objects occupy now, departed ones dropped: the one
// identity-resolution rule every group gesture rests on.
- (NSIndexSet *)rowsForTracks:(NSArray<AudioTrack *> *)tracks;

// Plays the topmost selected row, as a double-click does.
- (void)playSelectedTrack;

- (BOOL)isCurrentTrack:(AudioTrack *)track;
- (AudioTrack * _Nullable)trackForURL:(NSURL *)url;

- (NSIndexSet *)indexesOfTracksWithURL:(NSURL *)url;
// VibePlaylist's: stamps every row sounding what track sounds, YES when one of
// them is current.
- (BOOL)stampTracksSounding:(AudioTrack *)track usingBlock:(void (NS_NOESCAPE ^)(AudioTrack *track))stamp;

- (void)reloadCurrentTrack;
- (void)reloadTrackAtIndex:(NSUInteger)index;
- (void)reloadTrack:(AudioTrack *)track;

// For a whole-list change (the folder-artwork setting, the playlist's theme).
// Selection and scroll survive.
- (void)reloadAllTracks;

// On-screen rows only, for a *repeated* whole-list change: a bulk open would
// otherwise pay a full reloadData per cover that lands.
- (void)reloadVisibleTracks;

// A no-op while the row is visible; under shuffle it centers the row, clamped
// at the list's ends, once per track.
- (void)scrollCurrentTrackToVisible;

@end

NS_ASSUME_NONNULL_END
