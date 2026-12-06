//
//  DebugBPMScan.m
//  Vibe
//

#import "DebugCommonVerbs.h"

#if DEBUG

#import "AudioAnalysisObservers.h"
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

NSString *VibeDebugBPMScanJSON(NSString *rawPath) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:rawPath.stringByExpandingTildeInPath];
        id result = nil;
        id<AudioWaveformSink> sink = nil;
        NSDictionary *timing = nil;
        NSError *error = nil;
        if (!VibeAnalyzeFileWindow(url, 0, 0, AudioBPMAnalyzer.waveformObserver, &result, &sink, &timing, &error)) {
            return VibeScanErrorJSON(error);
        }
        NSArray<NSNumber *> *tempos = [AudioBPMAnalyzer temposInResults:@{AudioBPMAnalyzer.waveformObserver.identifier: result ?: @[]}];
        return VibeScanJSONForDictionary(@{
            @"ok": @YES,
            @"bpm": tempos.firstObject ?: @0,
            @"tempos": tempos,
            @"candidates": ((AudioBPMAnalyzer *)sink).weighedCandidates,
            @"timing": timing,
        });
    }
}

NSString *VibeDebugKeyScanJSON(NSString *rawPath) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:rawPath.stringByExpandingTildeInPath];
        id result = nil;
        id<AudioWaveformSink> sink = nil;
        NSDictionary *timing = nil;
        NSError *error = nil;
        if (!VibeAnalyzeFileWindow(url, 0, 0, AudioKeyAnalyzer.waveformObserver, &result, &sink, &timing, &error)) {
            return VibeScanErrorJSON(error);
        }
        VibeMusicalKey key = [AudioKeyAnalyzer keyInResults:@{AudioKeyAnalyzer.waveformObserver.identifier: result ?: @(-1)}];
        return VibeScanJSONForDictionary(@{
            @"ok": @YES,
            @"key": VibeMusicalKeyMusicalName(key),
            @"camelot": VibeMusicalKeyCamelotName(key),
            @"index": @(key),
            @"tuningCents": @(((AudioKeyAnalyzer *)sink).tuningCents),
            @"timing": timing,
        });
    }
}

#endif
