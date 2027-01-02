//
//  DebugAnalysisScan.m
//  Vibe
//

#import "DebugCommonVerbs.h"

#if DEBUG

#import "AudioAnalysisObservers.h"
#import "AudioKeyAnalyzer+Debug.h"
#import "MusicalKey.h"

// See DebugCommonVerbs.h for the contract. The decode is the tempo report's
// (VibeAnalyzeFileWindow), so the result is what an in-app load would detect.

static NSString *VibeScanJSONForDictionary(NSDictionary *reply) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSString *VibeScanErrorJSON(NSError *error) {
    return VibeScanJSONForDictionary(@{@"error": error.localizedDescription ?: @"unknown"});
}

// Decodes the file through one observer and answers the reply the block
// builds from its result and sink, with "ok" and the timing added, or the
// error.
static NSString *VibeScanFile(NSString *rawPath, AudioWaveformObserver *observer,
                              NSDictionary *(^reply)(id result, id<AudioWaveformSink> sink)) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:rawPath.stringByExpandingTildeInPath];
        id result = nil;
        id<AudioWaveformSink> sink = nil;
        NSDictionary *timing = nil;
        NSError *error = nil;
        if (!VibeAnalyzeFileWindow(url, 0, 0, observer, &result, &sink, &timing, &error)) {
            return VibeScanErrorJSON(error);
        }
        NSMutableDictionary *json = [reply(result, sink) mutableCopy];
        json[@"ok"] = @YES;
        json[@"timing"] = timing;
        return VibeScanJSONForDictionary(json);
    }
}

NSString *VibeDebugBPMScanJSON(NSString *rawPath) {
    AudioWaveformObserver *observer = AudioBPMAnalyzer.waveformObserver;
    return VibeScanFile(rawPath, observer, ^NSDictionary *(id result, id<AudioWaveformSink> sink) {
        NSArray<NSNumber *> *tempos = [AudioBPMAnalyzer temposInResults:@{observer.identifier: result ?: @[]}];
        return @{
            @"bpm": tempos.firstObject ?: @0,
            @"tempos": tempos,
            @"candidates": ((AudioBPMAnalyzer *)sink).weighedCandidates,
        };
    });
}

NSString *VibeDebugKeyScanJSON(NSString *rawPath) {
    AudioWaveformObserver *observer = AudioKeyAnalyzer.waveformObserver;
    return VibeScanFile(rawPath, observer, ^NSDictionary *(id result, id<AudioWaveformSink> sink) {
        VibeMusicalKey key = [AudioKeyAnalyzer keyInResults:@{observer.identifier: result ?: @(-1)}];
        return @{
            @"key": VibeMusicalKeyMusicalName(key),
            @"camelot": VibeMusicalKeyCamelotName(key),
            @"index": @(key),
            @"tuningCents": @(((AudioKeyAnalyzer *)sink).tuningCents),
            @"notes": ((AudioKeyAnalyzer *)sink).debugNoteEnergies,
        };
    });
}

NSString *VibeDebugGridScanJSON(NSString *rawPath) {
    return VibeScanFile(rawPath, VibeBeatGridAnalyzer.waveformObserver,
                        ^NSDictionary *(id result, id<AudioWaveformSink> sink) {
        return @{
            @"bpm": @(((VibeBeatGridAnalyzer *)sink).tempo),
            @"grids": result ?: @[],
        };
    });
}

#endif
