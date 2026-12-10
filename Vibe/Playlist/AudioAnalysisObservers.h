//
//  AudioAnalysisObservers.h
//  Vibe
//
//  Vibe's binding of the tempo and key analyzers to the waveform decode.
//  Each analyzer is its own sink, and each shell attaches the observers its
//  settings ask for. Neither analyzer nor the loader imports the other.
//

#import "AudioBeatGridAnalyzer.h"
#import "AudioBPMAnalyzer.h"
#import "AudioKeyAnalyzer.h"
#import "AudioWaveformObserver.h"

NS_ASSUME_NONNULL_BEGIN

@interface AudioBPMAnalyzer (WaveformObserver) <AudioWaveformSink>

// Identified as "tempos". Its result is finishRanked's, an array of
// NSNumber tempos, likeliest first.
@property (class, readonly) AudioWaveformObserver *waveformObserver;

// The tempos in a decode's results, likeliest first. Empty when they are
// absent or undetectable.
+ (NSArray<NSNumber *> *)temposInResults:(NSDictionary<NSString *, id> *)results;

@end

@interface AudioKeyAnalyzer (WaveformObserver) <AudioWaveformSink>

// Identified as "key". Its result is the key, an NSNumber.
@property (class, readonly) AudioWaveformObserver *waveformObserver;

// The key in a decode's results, or VibeMusicalKeyNone when it is absent or
// undetectable.
+ (VibeMusicalKey)keyInResults:(NSDictionary<NSString *, id> *)results;

@end

// The beat grid is off in Vibe: only the scan_grid debug verb and the
// component benchmarks attach this observer. No shell does.
@interface AudioBeatGridAnalyzer (WaveformObserver) <AudioWaveformSink>

// Identified as "beatGrids". Its result is an array of grid property lists:
// at the tempo, at half of it, and at double it.
@property (class, readonly) AudioWaveformObserver *waveformObserver;

// The grids in a decode's results, in the result's order. Empty when they
// are absent or unreadable.
+ (NSArray<AudioBeatGrid *> *)gridsInResults:(NSDictionary<NSString *, id> *)results;

@end

// One window of a local file through one sink of `observer`, finished on the
// calling thread. It decodes as the waveform loader does, so the result is
// what an in-app load detects. The window is in CD frames, as AudioTrack's
// is, and an end of 0 runs to the file's end. outResult takes the sink's
// result, and outSink the sink, for an analyzer's reports after its finish.
// outTiming splits the decode from the analysis. NO with `error` set when the
// file does not open or read. TRAP: a read of a cloud placeholder waits for
// the provider to download it, so a caller asks PlaceholderFiles first.
FOUNDATION_EXPORT BOOL VibeAnalyzeFileWindow(NSURL *url, NSUInteger cueStart, NSUInteger cueEnd,
                                             AudioWaveformObserver *observer,
                                             id _Nullable __strong *_Nonnull outResult,
                                             id<AudioWaveformSink> _Nullable __strong *_Nullable outSink,
                                             NSDictionary<NSString *, NSNumber *> *_Nullable __strong *_Nullable outTiming,
                                             NSError *_Nullable __autoreleasing *_Nullable error);

NS_ASSUME_NONNULL_END
