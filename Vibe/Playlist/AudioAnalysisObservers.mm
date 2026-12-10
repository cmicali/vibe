//
//  AudioAnalysisObservers.mm
//  Vibe
//

#import "AudioAnalysisObservers.h"
#import <AVFAudio/AVFAudio.h>
#import "AudioFileHandle.h"
#import "AudioWaveform.h"
#import "CueWindowMath.h"

#include <math.h>

@implementation AudioBPMAnalyzer (WaveformObserver)

+ (AudioWaveformObserver *)waveformObserver {
    static AudioWaveformObserver *observer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        observer = [[AudioWaveformObserver alloc] initWithIdentifier:@"tempos"
                sinkFactory:^id<AudioWaveformSink>(double sampleRate, NSRange window) {
            return [[AudioBPMAnalyzer alloc] initWithSampleRate:sampleRate];
        }];
    });
    return observer;
}

- (id)waveformResult {
    return [self finishRanked];
}

// A bad tempo degrades to unknown: it is no reason to drop good waveform data.
+ (NSArray<NSNumber *> *)temposInResults:(NSDictionary<NSString *, id> *)results {
    id tempos = results[AudioBPMAnalyzer.waveformObserver.identifier];
    if (![tempos isKindOfClass:NSArray.class]) {
        return @[];
    }
    for (id tempo in tempos) {
        float bpm = [tempo isKindOfClass:NSNumber.class] ? [tempo floatValue] : 0;
        if (!isfinite(bpm) || bpm <= 0) {
            return @[];
        }
    }
    return tempos;
}

@end

@implementation AudioKeyAnalyzer (WaveformObserver)

+ (AudioWaveformObserver *)waveformObserver {
    static AudioWaveformObserver *observer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        observer = [[AudioWaveformObserver alloc] initWithIdentifier:@"key"
                sinkFactory:^id<AudioWaveformSink>(double sampleRate, NSRange window) {
            return [[AudioKeyAnalyzer alloc] initWithSampleRate:sampleRate];
        }];
    });
    return observer;
}

- (id)waveformResult {
    return @([self finish]);
}

// TRAP: 0 is C major, so an absent or unreadable key must answer
// VibeMusicalKeyNone, never the 0 a message to nil returns.
+ (VibeMusicalKey)keyInResults:(NSDictionary<NSString *, id> *)results {
    id key = results[AudioKeyAnalyzer.waveformObserver.identifier];
    double value = [key isKindOfClass:NSNumber.class] ? [key doubleValue] : NAN;
    return value >= 0 && value < 24 && value == floor(value) ? (VibeMusicalKey)value : VibeMusicalKeyNone;
}

@end

@implementation AudioBeatGridAnalyzer (WaveformObserver)

+ (AudioWaveformObserver *)waveformObserver {
    static AudioWaveformObserver *observer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        observer = [[AudioWaveformObserver alloc] initWithIdentifier:@"beatGrids"
                sinkFactory:^id<AudioWaveformSink>(double sampleRate, NSRange window) {
            return [[AudioBeatGridAnalyzer alloc] initWithSampleRate:sampleRate];
        }];
    });
    return observer;
}

- (id)waveformResult {
    NSMutableArray *grids = [NSMutableArray array];
    for (AudioBeatGrid *grid in [self finish]) {
        [grids addObject:grid.propertyList];
    }
    return grids;
}

+ (NSArray<AudioBeatGrid *> *)gridsInResults:(NSDictionary<NSString *, id> *)results {
    id lists = results[AudioBeatGridAnalyzer.waveformObserver.identifier];
    if (![lists isKindOfClass:NSArray.class]) {
        return @[];
    }
    NSMutableArray<AudioBeatGrid *> *grids = [NSMutableArray array];
    for (id list in lists) {
        AudioBeatGrid *grid = [[AudioBeatGrid alloc] initWithPropertyList:list];
        if (!grid) {
            return @[];
        }
        [grids addObject:grid];
    }
    return grids;
}

@end

static NSError *VibeAnalyzeFileError(NSString *description, NSError *underlying) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey];
    info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:info];
}

BOOL VibeAnalyzeFileWindow(NSURL *url, NSUInteger cueStart, NSUInteger cueEnd,
                           AudioWaveformObserver *observer, id __strong *outResult,
                           id<AudioWaveformSink> __strong *outSink,
                           NSDictionary<NSString *, NSNumber *> *__strong *outTiming,
                           NSError *__autoreleasing *error) {
    NSError *readError = nil;
    AudioFileHandle *file = [[AudioFileHandle alloc] initForReading:url interleaved:YES error:&readError];
    NSUInteger numChannels = file.processingFormat.channelCount;
    double sampleRate = file.processingFormat.sampleRate;
    NSRange window = file ? VibeCueWindow(cueStart, cueEnd, sampleRate, file.length, file.lengthIsEstimated)
                          : NSMakeRange(0, 0);
    if (window.length == 0 || numChannels == 0) {
        if (error) {
            *error = VibeAnalyzeFileError([NSString stringWithFormat:@"could not open %@: %@", url.path,
                                           readError.localizedDescription ?: @"no audio"], readError);
        }
        return NO;
    }
    if (window.location > 0 && ![file seekToFrame:(AVAudioFramePosition)window.location error:&readError]) {
        if (error) {
            *error = VibeAnalyzeFileError([NSString stringWithFormat:@"seek failed in %@", url.path], readError);
        }
        return NO;
    }
    const AVAudioFrameCount kBlockFrames = 65536;
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                             frameCapacity:kBlockFrames];
    NSMutableData *monoScratch = numChannels > 1 ? [NSMutableData dataWithLength:kBlockFrames * sizeof(float)] : nil;
    id<AudioWaveformSink> sink = [observer sinkForSampleRate:sampleRate window:window];
    AVAudioFramePosition end = (AVAudioFramePosition)NSMaxRange(window);
    uint64_t decodeNanos = 0, appendNanos = 0;
    AVAudioFramePosition frames = 0;
    while (file.framePosition < end) {
        uint64_t phaseStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        AVAudioFrameCount want = (AVAudioFrameCount)MIN((AVAudioFramePosition)kBlockFrames, end - file.framePosition);
        if (![file readIntoBuffer:buffer frameCount:want error:&readError]) {
            if (error) {
                *error = VibeAnalyzeFileError([NSString stringWithFormat:@"read failed at frame %lld of %@",
                                               file.framePosition, url.path], readError);
            }
            return NO;
        }
        if (buffer.frameLength == 0) {
            break; // a truncated file must not spin forever
        }
        const float *mono = AudioWaveformMonoMix(buffer.floatChannelData[0], (float *)monoScratch.mutableBytes,
                                                 buffer.frameLength, numChannels);
        decodeNanos += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - phaseStart;
        phaseStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        [sink appendMonoSamples:mono frameCount:buffer.frameLength];
        appendNanos += clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - phaseStart;
        frames += buffer.frameLength;
    }
    uint64_t finishStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    *outResult = [sink waveformResult];
    uint64_t finishNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - finishStart;
    if (outSink) {
        *outSink = sink;
    }
    if (outTiming) {
        // decodeSeconds includes the mono downmix, which dump_timing's in-app
        // entries count under chunkSeconds. The two agree on the total only.
        *outTiming = @{
            @"audioSeconds": @((double)frames / sampleRate),
            @"decodeSeconds": @((double)decodeNanos / NSEC_PER_SEC),
            @"analyzeSeconds": @((double)(appendNanos + finishNanos) / NSEC_PER_SEC),
            @"streamSeconds": @((double)appendNanos / NSEC_PER_SEC),
            @"finishSeconds": @((double)finishNanos / NSEC_PER_SEC),
        };
    }
    return YES;
}
