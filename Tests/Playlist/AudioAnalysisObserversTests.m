//
//  AudioAnalysisObserversTests.m
//  VibeTests
//
//  How Vibe reads its tempo, key, and beat grids from a decode's results. A
//  bad value degrades to unknown. The entry files it as it came, which
//  vibe-libs' CodableAudioWaveformTests checks.
//

#import <XCTest/XCTest.h>
#import <AVFAudio/AVFAudio.h>
#import "AudioAnalysisObservers.h"

// A click every half second, 120 BPM, as a mono WAV in the temporary folder.
static NSURL *VibeWriteClickTrack(double seconds) {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
                                         [NSString stringWithFormat:@"clicks-%@.wav", NSUUID.UUID.UUIDString]]];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1];
    AVAudioFile *file = [[AVAudioFile alloc] initForWriting:url settings:format.settings error:NULL];
    AVAudioFrameCount frames = (AVAudioFrameCount)(seconds * 44100);
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
    buffer.frameLength = frames;
    for (AVAudioFrameCount i = 0; i < frames; i++) {
        AVAudioFrameCount sinceClick = i % 22050;
        buffer.floatChannelData[0][i] = sinceClick < 441 ? 0.8f * (float)sin(i * 0.3) : 0;
    }
    [file writeFromBuffer:buffer error:NULL];
    return url;
}

@interface AudioAnalysisObserversTests : XCTestCase
@end

@implementation AudioAnalysisObserversTests

- (void)testAnyBadTempoMakesTheListUnknown {
    NSString *tempo = AudioBPMAnalyzer.waveformObserver.identifier;
    for (id bad in @[@((float)NAN), @((float)INFINITY), @-5.0f, @0.0f, @"128"]) {
        XCTAssertEqualObjects(([AudioBPMAnalyzer temposInResults:@{tempo: @[@128.0f, bad]}]), @[],
                              @"bpm %@ must make the list unknown", bad);
    }
    XCTAssertEqualObjects([AudioBPMAnalyzer temposInResults:@{tempo: @128.0f}], @[], @"one number is not a list");
    XCTAssertEqualObjects([AudioBPMAnalyzer temposInResults:@{}], @[]);
    XCTAssertEqualObjects(([AudioBPMAnalyzer temposInResults:@{tempo: @[@128.0f, @64.0f]}]), (@[@128.0f, @64.0f]));
}

- (void)testAbsentKeyDecodesAsNone {
    // Not the 0 an integer decode fabricates, which is C major.
    NSString *tempo = AudioBPMAnalyzer.waveformObserver.identifier;
    XCTAssertEqual([AudioKeyAnalyzer keyInResults:@{tempo: @[@120.0f]}], VibeMusicalKeyNone);
    XCTAssertEqual([AudioKeyAnalyzer keyInResults:@{}], VibeMusicalKeyNone);
}

- (void)testOutOfRangeOrWrongClassKeyIsCoercedToNone {
    // 0 is a valid key (C major), so the coercion must come from range and
    // class checks, never from a nil-ish read.
    NSString *key = AudioKeyAnalyzer.waveformObserver.identifier;
    for (id bad in @[@(24), @(-2), @(3.5), @"8A", @[@(3)]]) {
        XCTAssertEqual([AudioKeyAnalyzer keyInResults:@{key: bad}], VibeMusicalKeyNone, @"key %@ must coerce to none", bad);
    }
    XCTAssertEqual([AudioKeyAnalyzer keyInResults:@{key: @(0)}], 0, @"C major is preserved, not mistaken for absent");
    XCTAssertEqual([AudioKeyAnalyzer keyInResults:@{key: @(9)}], 9);
}

- (void)testFileAnalysisReadsOnlyTheWindowAndReportsEveryCandidate {
    NSURL *url = VibeWriteClickTrack(12);
    id result = nil;
    id<AudioWaveformSink> sink = nil;
    NSDictionary<NSString *, NSNumber *> *timing = nil;
    NSError *error = nil;
    XCTAssertTrue(VibeAnalyzeFileWindow(url, 0, 0, AudioBPMAnalyzer.waveformObserver, &result, &sink, &timing, &error), @"%@", error);
    XCTAssertEqualWithAccuracy(timing[@"audioSeconds"].doubleValue, 12, 0.01);
    NSArray<NSNumber *> *tempos = [AudioBPMAnalyzer temposInResults:@{AudioBPMAnalyzer.waveformObserver.identifier: result}];
    XCTAssertEqualWithAccuracy(tempos.firstObject.doubleValue, 120, 2);
    NSArray<NSArray<NSNumber *> *> *candidates = ((AudioBPMAnalyzer *)sink).weighedCandidates;
    XCTAssertGreaterThan(candidates.count, 0u);
    XCTAssertEqual(candidates.firstObject.count, 20u, @"the tempo, then the 19 picker features");

    // CD frames: seconds 2 to 10.
    XCTAssertTrue(VibeAnalyzeFileWindow(url, 150, 750, AudioBPMAnalyzer.waveformObserver, &result, NULL, &timing, &error), @"%@", error);
    XCTAssertEqualWithAccuracy(timing[@"audioSeconds"].doubleValue, 8, 0.01);
    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];

    XCTAssertFalse(VibeAnalyzeFileWindow(url, 0, 0, AudioBPMAnalyzer.waveformObserver, &result, NULL, NULL, &error));
    XCTAssertNotNil(error);
}

// The grid's result reads back as three grids, at the tempo, half, and
// double, with the beats on the clicks.
- (void)testFileAnalysisFindsTheGridOnTheClicks {
    NSURL *url = VibeWriteClickTrack(12);
    id result = nil;
    NSError *error = nil;
    XCTAssertTrue(VibeAnalyzeFileWindow(url, 0, 0, AudioBeatGridAnalyzer.waveformObserver, &result, NULL, NULL,
                                        &error), @"%@", error);
    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
    NSArray<AudioBeatGrid *> *grids =
        [AudioBeatGridAnalyzer gridsInResults:@{AudioBeatGridAnalyzer.waveformObserver.identifier: result}];
    XCTAssertEqual(grids.count, 3u);
    XCTAssertEqualWithAccuracy(grids[0].finalTempo, 120, 0.01);
    XCTAssertEqualWithAccuracy(grids[1].finalTempo, 60, 0.01);
    XCTAssertEqualWithAccuracy(grids[2].finalTempo, 240, 0.02);
    double offset = fmod([grids[0] timeOfBeat:0], 0.5);
    XCTAssertLessThan(MIN(offset, 0.5 - offset), 0.002, @"%@", grids[0]);
}

- (void)testAMalformedGridMakesTheListEmpty {
    NSString *grids = AudioBeatGridAnalyzer.waveformObserver.identifier;
    XCTAssertEqualObjects([AudioBeatGridAnalyzer gridsInResults:@{}], @[]);
    XCTAssertEqualObjects([AudioBeatGridAnalyzer gridsInResults:@{grids: @{}}], @[]);
    XCTAssertEqualObjects([AudioBeatGridAnalyzer gridsInResults:@{grids: @[@{@"version": @1}]}], @[]);
}

@end
