//
//  TempoReport.h
//  Vibe
//
//  Beta and debug builds only: the body compiles under DEBUG ||
//  VIBE_BETA_DEBUG, so a call outside that gate fails to link.
//
//  A tempo report is JSON Lines, one object per track. Each names the track
//  for matching against public tempo databases: the full path, artist, title,
//  album, ISRC and MusicBrainz recording id. It carries the tags the app's
//  tempo reads (genre, BPM), the analyzer's ranked tempos, the automatic
//  tempo, and every candidate the analyzer weighed with its picker features.
//  A pick line adds the tempo the user picked. fit-tempo-picker.py reads both.
//

#import <Foundation/Foundation.h>

@class AudioTrack;
@class AudioTrackMetadataCache;

NS_ASSUME_NONNULL_BEGIN

@interface TempoReport : NSObject

// Settings > Advanced > Tempo report. Walks `folder`, analyzes each playable
// file in the background, and writes one line per file to `output`. A cloud
// placeholder is not downloaded, and its line says it was skipped. progress
// runs on main after each file. completion runs on main once, with nil, or
// the error that stopped the report. Cancelling the returned progress stops
// it after the files in flight. Main thread.
+ (NSProgress *)writeReportOfFolder:(NSURL *)folder
                              toURL:(NSURL *)output
                      metadataCache:(AudioTrackMetadataCache *)cache
                           progress:(void (^)(int64_t done, int64_t total))progress
                         completion:(void (^)(NSError *_Nullable error))completion;

// Appends a line for a Tempo menu pick to the pick log, from a fresh analysis
// of the row, off main. A row whose file is a cloud placeholder gets no
// candidates. Main thread, before the pick is stamped.
+ (void)logPickOfTempo:(float)chosen forTrack:(AudioTrack *)track;

// The pick log's lines, for Save Debug Info. Nil when there are none. Any
// thread.
+ (nullable NSString *)pickLogText;

@end

NS_ASSUME_NONNULL_END
