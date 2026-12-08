//
//  TempoReport.m
//  Vibe
//

#import "TempoReport.h"

#if DEBUG || VIBE_BETA_DEBUG

#import "AudioAnalysisObservers.h"
#import "AudioTrack.h"
#import "AudioTrackMetadata.h"
#import "AudioTrackMetadataCache.h"
#import "CueWindowMath.h"
#import "NSBundle+BuildInfo.h"
#import "PlaceholderFiles.h"
#import "PlayableExtensions.h"

// A pick log past this starts over, so a long beta never grows it unbounded.
static const unsigned long long kVibePickLogMaxBytes = 8 * 1024 * 1024;

static NSURL *VibePickLogURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory
                                                          inDomain:NSUserDomainMask
                                                 appropriateForURL:nil
                                                            create:YES
                                                             error:NULL];
    return [support URLByAppendingPathComponent:@"tempo-picks.jsonl"];
}

static dispatch_queue_t VibePickLogQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.commonwealthrecordings.Vibe.tempo-picks",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static NSData *VibeJSONLine(NSDictionary *record) {
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:record
            options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:NULL] mutableCopy];
    [line appendBytes:"\n" length:1];
    return line;
}

// Who the track is and what its tags say. A cue row's names are the sheet's,
// and its file's tags describe the whole image, so it reports no tagged BPM.
static NSMutableDictionary *VibeTempoRecordOfTrack(AudioTrack *track) {
    AudioTrackMetadata *metadata = track.metadata;
    NSMutableDictionary *record = [NSMutableDictionary dictionary];
    record[@"file"] = track.url.path;
    if (track.isWindowed) {
        record[@"cueStart"] = @((double)track.cueStart / kVibeCDFramesPerSecond);
        record[@"cueEnd"] = @((double)track.cueEnd / kVibeCDFramesPerSecond);
    }
    record[@"title"] = track.cueTitle ?: (metadata.hasTitleTag ? metadata.title : nil);
    record[@"artist"] = track.cuePerformer ?: metadata.artist;
    record[@"album"] = metadata.album;
    record[@"albumArtist"] = metadata.albumArtist;
    record[@"year"] = metadata.year > 0 ? @(metadata.year) : nil;
    record[@"isrc"] = metadata.isrc;
    record[@"musicBrainzRecordingID"] = metadata.musicBrainzRecordingID;
    record[@"genre"] = metadata.genre;
    record[@"taggedBPM"] = @(track.rowTagMetadata.bpm);
    record[@"duration"] = metadata.duration > 0 ? @(metadata.duration) : nil;
    record[@"build"] = [NSString stringWithFormat:@"%@ %@", NSBundle.mainBundle.vibeVersionString,
                        NSBundle.mainBundle.vibeGitString];
    return record;
}

// The analysis of the track's window: its ranked tempos and every candidate
// the picker weighed, or the error. A placeholder is skipped, not downloaded.
static void VibeAddAnalysis(NSMutableDictionary *record, AudioTrack *track) {
    if ([PlaceholderFiles isDatalessFile:track.url]) {
        record[@"skipped"] = @"not downloaded";
        return;
    }
    id result = nil;
    id<AudioWaveformSink> sink = nil;
    NSDictionary *timing = nil;
    NSError *error = nil;
    if (!VibeAnalyzeFileWindow(track.url, track.cueStart, track.cueEnd, AudioBPMAnalyzer.waveformObserver,
                               &result, &sink, &timing, &error)) {
        record[@"error"] = error.localizedDescription ?: @"unknown";
        return;
    }
    record[@"tempos"] = [AudioBPMAnalyzer temposInResults:@{AudioBPMAnalyzer.waveformObserver.identifier: result ?: @[]}];
    record[@"candidates"] = ((AudioBPMAnalyzer *)sink).weighedCandidates;
    record[@"audioSeconds"] = timing[@"audioSeconds"];
}

static NSArray<NSURL *> *VibePlayableFilesInFolder(NSURL *folder) {
    NSArray<NSURLResourceKey> *keys = @[NSURLIsDirectoryKey, NSURLIsRegularFileKey];
    NSDirectoryEnumerator<NSURL *> *walk = [NSFileManager.defaultManager enumeratorAtURL:folder
            includingPropertiesForKeys:keys
                               options:NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants
                          errorHandler:nil];
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *url in walk) {
        NSNumber *isDirectory = nil;
        [url getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:NULL];
        if (isDirectory.boolValue) {
            // Listing a folder the provider has not fetched would wait for it.
            if ([PlaceholderFiles isDatalessDirectory:url]) {
                [walk skipDescendants];
            }
            continue;
        }
        if ([PlayableExtensions.lookup containsObject:url.pathExtension.lowercaseString]) {
            [files addObject:url];
        }
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [a.path localizedStandardCompare:b.path];
    }];
    return files;
}

@implementation TempoReport

+ (NSProgress *)writeReportOfFolder:(NSURL *)folder
                              toURL:(NSURL *)output
                      metadataCache:(AudioTrackMetadataCache *)cache
                           progress:(void (^)(int64_t, int64_t))progress
                         completion:(void (^)(NSError *))completion {
    NSProgress *report = [NSProgress discreteProgressWithTotalUnitCount:-1];
    NSOperationQueue *analyses = [[NSOperationQueue alloc] init];
    analyses.qualityOfService = NSQualityOfServiceUtility;
    analyses.maxConcurrentOperationCount = MAX(1, (NSInteger)NSProcessInfo.processInfo.activeProcessorCount / 2);
    report.cancellationHandler = ^{
        [analyses cancelAllOperations];
    };
    dispatch_queue_t writes = dispatch_queue_create("com.commonwealthrecordings.Vibe.tempo-report", DISPATCH_QUEUE_SERIAL);
    void (^finish)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(error);
        });
    };
    dispatch_async(writes, ^{
        BOOL scoped = [folder startAccessingSecurityScopedResource];
        NSArray<NSURL *> *files = VibePlayableFilesInFolder(folder);
        NSError *error = nil;
        if (![NSData.data writeToURL:output options:NSDataWritingAtomic error:&error]) {
            if (scoped) [folder stopAccessingSecurityScopedResource];
            finish(error);
            return;
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingToURL:output error:&error];
        if (!handle) {
            if (scoped) [folder stopAccessingSecurityScopedResource];
            finish(error);
            return;
        }
        report.totalUnitCount = (int64_t)files.count;
        NSMutableDictionary<NSURL *, AudioTrack *> *tracks = [NSMutableDictionary dictionary];
        for (NSURL *url in files) {
            tracks[url] = [AudioTrack withURL:url];
        }
        // Tags first, as the playlist's scan reads them: from the cache, or
        // parsed and cached. Then each file's analysis, in parallel.
        [cache readMetadataOfURLs:files policy:VibeMetadataReadPolicyLocal deliveryQueue:writes
                           result:^(VibeMetadataReadResult *read) {
            if (read.metadata) {
                [tracks[read.url] installMetadataIfUnresolved:read.metadata];
            }
        } completion:^{
            for (NSURL *url in files) {
                AudioTrack *track = tracks[url];
                [analyses addOperationWithBlock:^{
                    NSMutableDictionary *record = VibeTempoRecordOfTrack(track);
                    VibeAddAnalysis(record, track);
                    track.detectedTempos = record[@"tempos"] ?: @[];
                    record[@"automatic"] = @(track.automaticBPM);
                    NSData *line = VibeJSONLine(record);
                    dispatch_async(writes, ^{
                        [handle writeData:line];
                        report.completedUnitCount += 1;
                        int64_t done = report.completedUnitCount, total = report.totalUnitCount;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            progress(done, total);
                        });
                    });
                }];
            }
            [analyses addBarrierBlock:^{
                dispatch_async(writes, ^{
                    [handle closeFile];
                    if (scoped) [folder stopAccessingSecurityScopedResource];
                    finish(nil);
                });
            }];
        }];
    });
    return report;
}

+ (void)logPickOfTempo:(float)chosen forTrack:(AudioTrack *)track {
    float automatic = track.automaticBPM;
    NSDate *when = NSDate.date;
    dispatch_async(VibePickLogQueue(), ^{
        NSMutableDictionary *record = VibeTempoRecordOfTrack(track);
        VibeAddAnalysis(record, track);
        record[@"automatic"] = @(automatic);
        record[@"chosen"] = @(chosen);
        record[@"picked"] = [[[NSISO8601DateFormatter alloc] init] stringFromDate:when];
        NSURL *url = VibePickLogURL();
        NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL][NSFileSize];
        if (size == nil || size.unsignedLongLongValue > kVibePickLogMaxBytes) {
            [NSData.data writeToURL:url options:NSDataWritingAtomic error:NULL];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingToURL:url error:NULL];
        [handle seekToEndOfFile];
        [handle writeData:VibeJSONLine(record)];
        [handle closeFile];
    });
}

+ (NSString *)pickLogText {
    __block NSString *text = nil;
    dispatch_sync(VibePickLogQueue(), ^{
        text = [NSString stringWithContentsOfURL:VibePickLogURL() encoding:NSUTF8StringEncoding error:NULL];
    });
    return text.length ? text : nil;
}

@end

#endif
