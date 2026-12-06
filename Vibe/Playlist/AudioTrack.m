//
//  AudioTrack.m
//  Vibe
//

#import "AudioTrack.h"
#import "FilePaths.h"
#import "AudioTrackMetadata.h"
#import "Formatters.h"
#import "NSURL+FilenameTitle.h"
#import "NSURL+Hash.h"
#import "VibePlaylistEntry.h"
#import "VibeTrackDisplay.h"
#import "VibeStrings.h"

#include <stdatomic.h>

@interface AudioTrack ()
@property(copy, readwrite) NSURL *url;
@property(atomic, strong, nullable, readwrite) AudioTrackMetadata *metadata;
// Atomic, so cacheKey's fast-path read cannot race the first store.
@property (atomic, copy, nullable) NSString *memoizedCacheKey;
@end

@implementation AudioTrack {
    NSTimeInterval _duration;
    NSString *_durationString;
    NSTimeInterval _durationStringDuration;
    // Both fixed with the window: a row is minted, never re-pointed.
    NSString *_sourceKey;
    // A cue row's own name — its TITLE, else "Track n" — or nil.
    NSString *_cueRowTitle;
    // The NSURL.cacheKeyGeneration memoizedCacheKey was computed under;
    // stored after it, so a reader matching it reads that key or a newer one.
    _Atomic uint64_t _memoizedCacheKeyGeneration;
}

- (instancetype)initWithURL:(NSURL *)url {
    self = [super init];
    if (self) {
        self.url = url;
        _duration = -1;
        _detectedKey = VibeMusicalKeyNone; // the zero-filled default is C major
        _detectedTempos = @[];
        _sourceKey = url.path ?: @"";
    }
    return self;
}

+ (AudioTrack *)withURL:(NSURL *)url {
    return [[AudioTrack alloc] initWithURL:url];
}

- (instancetype)initWithURL:(NSURL *)url cueStart:(NSUInteger)start cueEnd:(NSUInteger)end
                      title:(NSString *)title performer:(NSString *)performer
                      sheet:(NSURL *)sheet trackNumber:(NSInteger)trackNumber {
    self = [self initWithURL:url];
    if (self) {
        _cueStart = start;
        _cueEnd = end;
        _cueTitle = [title copy];
        _cuePerformer = [performer copy];
        _cueSheetURL = [sheet copy];
        _cueTrackNumber = trackNumber;
        _sourceKey = [self keyByAppendingWindowTo:url.path] ?: @"";
        // Its number, never the file's tag, which names the whole image and
        // would title every row alike.
        _cueRowTitle = _cueTitle.length > 0 ? _cueTitle
                : (self.isWindowed && trackNumber > 0
                        ? [NSString stringWithFormat:STR_LABEL_CUE_TRACK, (long)trackNumber] : nil);
    }
    return self;
}

+ (NSArray<AudioTrack *> *)rowsForEntries:(NSArray<VibePlaylistEntry *> *)entries {
    NSMutableArray<AudioTrack *> *rows = [NSMutableArray arrayWithCapacity:entries.count];
    for (VibePlaylistEntry *entry in entries) {
        // A whole file skips the cue initializer, which would spell the path twice.
        BOOL whole = !entry.isWindowed && !entry.cueSheetURL && !entry.cueTitle && !entry.cuePerformer
                && entry.cueTrackNumber == 0;
        [rows addObject:whole ? [AudioTrack withURL:entry.url]
                : [[AudioTrack alloc] initWithURL:entry.url cueStart:entry.cueStart cueEnd:entry.cueEnd
                                            title:entry.cueTitle performer:entry.cuePerformer
                                            sheet:entry.cueSheetURL trackNumber:entry.cueTrackNumber]];
    }
    return rows;
}

+ (NSArray<VibePlaylistEntry *> *)entriesForRows:(NSArray<AudioTrack *> *)rows {
    NSMutableArray<VibePlaylistEntry *> *entries = [NSMutableArray arrayWithCapacity:rows.count];
    for (AudioTrack *row in rows) {
        [entries addObject:[[VibePlaylistEntry alloc] initWithURL:row.url cueStart:row.cueStart cueEnd:row.cueEnd
                                                            title:row.cueTitle performer:row.cuePerformer
                                                            sheet:row.cueSheetURL trackNumber:row.cueTrackNumber
                                                         duration:row.duration displayTitle:row.displayTitle
                                                    displayArtist:row.displayArtist]];
    }
    return entries;
}

- (AudioTrack *)replacementAtURL:(NSURL *)url {
    AudioTrack *track = [[AudioTrack alloc] initWithURL:url cueStart:_cueStart cueEnd:_cueEnd
                                                  title:_cueTitle performer:_cuePerformer
                                                  sheet:_cueSheetURL trackNumber:_cueTrackNumber];
    track.duration = self.duration;
    track.detectedTempos = self.detectedTempos;
    track.chosenBPM = self.chosenBPM;
    track.detectedKey = self.detectedKey;
    return track;
}

- (BOOL)isWindowed {
    return _cueStart > 0 || _cueEnd > 0;
}

- (NSString *)sourceKey {
    return _sourceKey;
}

- (NSString *)standardizedSourceKey {
    return [self keyByAppendingWindowTo:VibeStandardizedAudioOpenPath(self.url)];
}

- (NSString *)keyByAppendingWindowTo:(NSString *)key {
    return VibeKeyByAppendingCueWindow(key, _cueStart, _cueEnd);
}

- (BOOL)installMetadataIfUnresolved:(AudioTrackMetadata *)metadata {
    @synchronized (self) {
        AudioTrackMetadata *installed = self.metadata;
        if (installed.parsedOK && (installed.cacheKey == metadata.cacheKey
                || [installed.cacheKey isEqualToString:metadata.cacheKey])) {
            return NO;
        }
        self.metadata = metadata;
        return YES;
    }
}

- (BOOL)deliverIfMetadataStillInstalled:(AudioTrackMetadata *)metadata
                              usingBlock:(NS_NOESCAPE dispatch_block_t)delivery {
    NSParameterAssert(delivery);
    @synchronized (self) {
        if (self.metadata != metadata) {
            return NO;
        }
        delivery();
        return YES;
    }
}

- (nullable NSString *)cacheKey {
    // Read before the stat, so a replacement landing during it stamps this
    // key stale.
    uint64_t generation = NSURL.cacheKeyGeneration;
    NSString *key = atomic_load(&_memoizedCacheKeyGeneration) == generation ? self.memoizedCacheKey : nil;
    if (!key) {
        // Outside the monitor: the stat can block indefinitely on a hung
        // mount or a dataless file, and would wedge every caller with it.
        // Concurrent callers may compute twice; the first store wins.
        key = [self.url cacheKey];
        if (!key) {
            // Probably transient: not memoized, so the next call retries.
            return nil;
        }
        @synchronized (self) {
            if (!self.memoizedCacheKey || atomic_load(&_memoizedCacheKeyGeneration) < generation) {
                self.memoizedCacheKey = key;
                atomic_store(&_memoizedCacheKeyGeneration, generation);
            }
            key = self.memoizedCacheKey;
        }
    }
    return key;
}

// The window's names win over the image's tags (vibe-libs' VibeTrackDisplay.h).
- (NSString *)title {
    AudioTrackMetadata *metadata = self.metadata;
    return VibeTrackTitle(metadata, self.url, _cueRowTitle) ?: (metadata.olderFormat ? metadata.title : nil)
           ?: self.url.filenameTitle ?: @"";
}

- (NSString *)artist {
    return VibeTrackArtist(self.metadata, _cuePerformer) ?: @"";
}

- (VibeImage *)cachedArt {
    return self.metadata.cachedArt;
}

- (VibeImage *)cachedThumbnail {
    return self.metadata.cachedThumbnail;
}

- (AudioTrackMetadata *)rowTagMetadata {
    return self.isWindowed ? nil : self.metadata;
}

// The tempos outside which a genre's track is read at the octave back into
// them. Measured on GiantSteps' Beatport genres, GTZAN, and a '90s hip-hop
// folder: each bound only corrects octave slips there. A range a genre
// "should" sit in broke more than it fixed, since annotations mark drum and
// bass at 87 and hip-hop at 134.
typedef struct {
    float slowest;
    float fastest;
} VibeGenreTempoBounds;

static const VibeGenreTempoBounds kVibeGenreAnyTempo = {0, INFINITY};

// TRAP: a genre tag is free text: "Hip-Hop/Rap", "R& B", "Drum'n'Bass",
// "funk-r-and-b". It is matched on its words, with "&", "+", and a lone or
// quoted "n" read as "and". A short alias must be a whole word, so "rap"
// never matches "Trap".
static VibeGenreTempoBounds VibeGenreTempoBoundsForGenre(NSString *genre) {
    if (genre.length == 0) {
        return kVibeGenreAnyTempo;
    }
    NSString *text = genre.lowercaseString;
    for (NSString *joiner in @[@"&", @"+", @"'n'", @"’n’", @"`n`"]) {
        text = [text stringByReplacingOccurrencesOfString:joiner withString:@" and "];
    }
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in [text componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) {
        if (word.length > 0) {
            [words addObject:[word isEqualToString:@"n"] ? @"and" : word];
        }
    }
    NSString *spaced = [NSString stringWithFormat:@" %@ ", [words componentsJoinedByString:@" "]];
    NSString *squashed = [words componentsJoinedByString:@""];
    BOOL (^has)(NSArray<NSString *> *, NSArray<NSString *> *) = ^BOOL(NSArray *parts, NSArray *wholeWords) {
        for (NSString *part in parts) {
            if ([squashed containsString:part]) {
                return YES;
            }
        }
        for (NSString *word in wholeWords) {
            if ([spaced containsString:[NSString stringWithFormat:@" %@ ", word]]) {
                return YES;
            }
        }
        return NO;
    };
    // First match wins. Hard dance and dubstep come before techno and house
    // so their names take no bound.
    if (has(@[@"drumandbass", @"dnb", @"dandb"], @[@"jungle"])) {
        return (VibeGenreTempoBounds){120, INFINITY};
    }
    if (has(@[@"hardcore", @"harddance", @"hardstyle", @"gabber", @"hardtechno", @"dubstep"], @[])) {
        return kVibeGenreAnyTempo;
    }
    if (has(@[@"trance", @"techno", @"house"], @[@"garage", @"ukg"])) {
        return (VibeGenreTempoBounds){95, INFINITY};
    }
    if (has(@[@"hiphop", @"boombap", @"rnb", @"rhythmandblues", @"neosoul"], @[@"rap", @"r and b", @"soul"])) {
        return (VibeGenreTempoBounds){0, 150};
    }
    return kVibeGenreAnyTempo;
}

- (float)detectedBPM {
    float likeliest = self.detectedTempos.firstObject.floatValue;
    VibeGenreTempoBounds bounds = VibeGenreTempoBoundsForGenre(self.metadata.genre);
    if (likeliest > bounds.fastest) {
        return likeliest / 2;
    }
    if (likeliest > 0 && likeliest < bounds.slowest) {
        return likeliest * 2;
    }
    return likeliest;
}

- (float)automaticBPM {
    float tagged = self.rowTagMetadata.bpm;
    return tagged > 0 ? tagged : self.detectedBPM;
}

- (float)bpm {
    float chosen = self.chosenBPM;
    return chosen > 0 ? chosen : self.automaticBPM;
}

- (VibeMusicalKey)key {
    // A message to nil metadata would answer 0, which is C major.
    AudioTrackMetadata *metadata = self.rowTagMetadata;
    VibeMusicalKey tagged = metadata ? metadata.key : VibeMusicalKeyNone;
    return tagged >= 0 ? tagged : self.detectedKey;
}

// The player's settled length, written on main by each shell's
// adoptSettledDurationOfTrack:. Until then a windowed row answers its window,
// and the last row the rest of its file.
- (NSTimeInterval)duration {
    NSTimeInterval duration;
    @synchronized (self) {
        duration = _duration;
    }
    if (duration >= 0) {
        return duration;
    }
    return VibeTrackDuration(self.metadata, _cueStart, _cueEnd);
}

- (void)setDuration:(NSTimeInterval)len {
    @synchronized (self) {
        _duration = len;
    }
}

- (NSString *)durationString {
    NSTimeInterval duration = self.duration;
    if (duration <= 0) {
        return @"";
    }
    // Main thread only: the monitor guards the memo pair, not Formatters,
    // which is not documented thread-safe.
    @synchronized (self) {
        if (!_durationString || _durationStringDuration != duration) {
            _durationString = [[Formatters sharedInstance] durationStringFromTimeInterval:duration];
            _durationStringDuration = duration;
        }
        return _durationString;
    }
}

- (BOOL)hasArtistAndTitle {
    return self.artist.length > 0 && VibeTrackTitle(self.metadata, self.url, _cueRowTitle).length > 0;
}

- (NSString *)displayTitle {
    return self.hasArtistAndTitle ? self.title : self.singleLineTitle;
}

- (NSString *)displayArtist {
    return self.hasArtistAndTitle ? self.artist : nil;
}

- (NSString *)singleLineTitle {
    if (self.hasArtistAndTitle) {
        // Positional specifiers: a translation may want the title first.
        return [NSString stringWithFormat:STR_LABEL_TRACK_ARTIST_TITLE, self.artist, self.title];
    }
    else {
        // No extension to strip: both fallbacks already did, and stripping a
        // tagged title would mangle "Vol. 2".
        return [self.title stringByReplacingOccurrencesOfString:@"_" withString:@" "];
    }
}

@end
