//
//  VibeBenchComponentsColumns.mm
//  VibeBenchComponents
//
//  The waveform pass with vibe-libs' columns riding it, as an export to
//  another program's waveform format would bind them: 1,000 columns a
//  second over four band sets, and 150 a second through a low-pass. Then
//  the columns alone, as a scan for results tops up a filed entry. Vibe
//  binds no columns itself. A version without them leaves this file out.
//

#import "VibeBenchComponents.h"

#if __has_include("VibeWaveformColumns.h")

#import "AudioWaveform.h"
#import "AudioWaveformLoader.h"
#import "VibeWaveformColumns.h"

#include <memory>

// Takes the columns as they complete and drops them, as a caller that maps
// them on the fly would, so a long file holds no more than a block's worth.
@interface VibeBenchComponentsColumnsSink : NSObject <AudioWaveformSink>
@property (nonatomic) VibeWaveformColumnBuilder *builder;
@property (nonatomic) NSUInteger columns;
@end

@implementation VibeBenchComponentsColumnsSink

- (void)appendMonoSamples:(const float *)samples frameCount:(NSUInteger)frameCount {
    [_builder appendMonoSamples:samples frameCount:frameCount];
    _columns += [_builder takeColumns].count;
}

- (id)waveformResult {
    return @(_columns + [_builder finish].count);
}

@end

static VibeWaveformColumnBand *Band(double low, double high, NSUInteger order) {
    return [VibeWaveformColumnBand bandFrom:low to:high order:order];
}

// The two observers: every band at 1,000 columns a second, and a low-pass
// at 150 a second.
static NSArray<AudioWaveformObserver *> *VibeBenchComponentsColumnObservers(void) {
    NSArray *sets = @[
        @[Band(0, 300, 1), Band(250, 1200, 1), Band(3000, 9000, 1)],
        @[Band(0, 400, 1)],
        @[Band(0, 200, 2), Band(200, 2000, 2), Band(2000, 0, 2)],
        @[Band(0, 100, 1), Band(300, 3000, 1), Band(1500, 0, 1)],
    ];
    AudioWaveformObserver *bands = [[AudioWaveformObserver alloc] initWithIdentifier:@"bench.columns.bands" filesResult:NO
                                                                         sinkFactory:^id<AudioWaveformSink>(double rate, NSRange window) {
        VibeBenchComponentsColumnsSink *sink = [VibeBenchComponentsColumnsSink new];
        sink.builder = [[VibeWaveformColumnBuilder alloc] initWithSampleRate:rate columnsPerSecond:1000
                                                                   lowPassHz:0 bandSets:sets];
        return sink;
    }];
    AudioWaveformObserver *lowPass = [[AudioWaveformObserver alloc] initWithIdentifier:@"bench.columns.lowpass" filesResult:NO
                                                                           sinkFactory:^id<AudioWaveformSink>(double rate, NSRange window) {
        VibeBenchComponentsColumnsSink *sink = [VibeBenchComponentsColumnsSink new];
        sink.builder = [[VibeWaveformColumnBuilder alloc] initWithSampleRate:rate columnsPerSecond:150
                                                                   lowPassHz:150 bandSets:@[]];
        return sink;
    }];
    return @[bands, lowPass];
}

static void VibeBenchComponentsRegisterColumns(void) {
    for (NSString *name in @[@"mp3-320", @"flac-16-44", @"aac-256", @"mp3-320-48k", @"mp3-320-60min"]) {
        // 0: the pass with the columns; 1: the columns alone.
        for (int pass = 0; pass < 2; pass++) {
            auto file = std::make_shared<VibeBenchComponentsFileState>();
            VibeBenchComponentsAdd(pass == 0 ? "waveform+columns" : "columns-only", name.UTF8String, "audio s",
                                   [name, file]() -> double {
                file->path = VibeBenchComponentsFile(name);
                return VibeBenchComponentsAudioSeconds(file->path);
            }, [file, pass]() {
                AudioWaveformLoader *loader = VibeBenchComponentsWaveformLoader(NO);
                loader.analysis = (VibeWaveformAnalysis){.observers = VibeBenchComponentsColumnObservers()};
                loader.observersOnly = pass == 1;
                CodableAudioWaveform *result = [loader load:file->path];
                VibeBenchComponentsRequire(result != nil && loader.isComplete
                                           && [result.unfiledResults[@"bench.columns.bands"] unsignedIntegerValue] > 0,
                                           "columns load failed");
            });
        }
    }
}
VIBE_BENCH_COMPONENTS_REGISTER(VibeBenchComponentsRegisterColumns)

#endif
