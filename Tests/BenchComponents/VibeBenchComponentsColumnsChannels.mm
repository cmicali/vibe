//
//  VibeBenchComponentsColumnsChannels.mm
//  VibeBenchComponents
//
//  The waveform pass with vibe-libs' columns riding it, bound as
//  VibeBenchComponentsColumns.mm binds them, but taking the decode's
//  channels: the bands keep the louder of two nearly equal channels and
//  lead by signed value, and the low-pass takes the channels' mean. Beside
//  the other file's numbers, it prices those two rules. It is a file of its
//  own on purpose: a version whose vibe-libs lacks them can't compile it,
//  so that version leaves out this file and keeps the other's benchmarks.
//

#import "VibeBenchComponents.h"

#if __has_include("VibeWaveformColumns.h")

#import "AudioWaveform.h"
#import "AudioWaveformLoader.h"
#import "VibeWaveformColumns.h"

#include <memory>

// Takes the channels and the columns as they complete, and drops the
// columns, as a caller that maps them on the fly would.
@interface VibeBenchComponentsChannelsSink : NSObject <AudioWaveformSink>
@property (nonatomic) VibeWaveformColumnBuilder *builder;
@property (nonatomic) NSUInteger columns;
@end

@implementation VibeBenchComponentsChannelsSink

- (void)appendMonoSamples:(const float *)samples frameCount:(NSUInteger)frameCount {
    [_builder appendMonoSamples:samples frameCount:frameCount];
    _columns += [_builder takeColumns].count;
}

- (void)appendInterleavedSamples:(const float *)samples
                      frameCount:(NSUInteger)frameCount
                    channelCount:(NSUInteger)channelCount {
    [_builder appendInterleavedSamples:samples frameCount:frameCount channelCount:channelCount];
    _columns += [_builder takeColumns].count;
}

- (id)waveformResult {
    return @(_columns + [_builder finish].count);
}

@end

static VibeWaveformColumnBand *ChannelsBand(double low, double high, NSUInteger order) {
    return [VibeWaveformColumnBand bandFrom:low to:high order:order];
}

static NSArray<AudioWaveformObserver *> *VibeBenchComponentsChannelObservers(void) {
    NSArray *sets = @[
        @[ChannelsBand(0, 300, 1), ChannelsBand(250, 1200, 1), ChannelsBand(3000, 9000, 1)],
        @[ChannelsBand(0, 400, 1)],
        @[ChannelsBand(0, 200, 2), ChannelsBand(200, 2000, 2), ChannelsBand(2000, 0, 2)],
        @[ChannelsBand(0, 100, 1), ChannelsBand(300, 3000, 1), ChannelsBand(1500, 0, 1)],
    ];
    AudioWaveformObserver *bands = [[AudioWaveformObserver alloc] initWithIdentifier:@"bench.channels.bands" filesResult:NO
                                                                         sinkFactory:^id<AudioWaveformSink>(double rate, NSRange window) {
        VibeBenchComponentsChannelsSink *sink = [VibeBenchComponentsChannelsSink new];
        sink.builder = [[VibeWaveformColumnBuilder alloc] initWithSampleRate:rate columnsPerSecond:1000 lowPassHz:0 bandSets:sets
                                                                        lead:VibeWaveformColumnLeadSignedValue
                                                         louderChannelWithin:0.001f];
        return sink;
    }];
    AudioWaveformObserver *lowPass = [[AudioWaveformObserver alloc] initWithIdentifier:@"bench.channels.lowpass" filesResult:NO
                                                                           sinkFactory:^id<AudioWaveformSink>(double rate, NSRange window) {
        VibeBenchComponentsChannelsSink *sink = [VibeBenchComponentsChannelsSink new];
        sink.builder = [[VibeWaveformColumnBuilder alloc] initWithSampleRate:rate columnsPerSecond:150 lowPassHz:150 bandSets:@[]
                                                                        lead:VibeWaveformColumnLeadMagnitude
                                                         louderChannelWithin:0];
        return sink;
    }];
    return @[bands, lowPass];
}

static void VibeBenchComponentsRegisterColumnsChannels(void) {
    for (NSString *name in @[@"mp3-320", @"flac-16-44", @"aac-256", @"mp3-320-48k", @"mp3-320-60min"]) {
        auto file = std::make_shared<VibeBenchComponentsFileState>();
        VibeBenchComponentsAdd("waveform+columns-channels", name.UTF8String, "audio s",
                               [name, file]() -> double {
            file->path = VibeBenchComponentsFile(name);
            return VibeBenchComponentsAudioSeconds(file->path);
        }, [file]() {
            AudioWaveformLoader *loader = VibeBenchComponentsWaveformLoader(NO);
            loader.analysis = (VibeWaveformAnalysis){.observers = VibeBenchComponentsChannelObservers()};
            CodableAudioWaveform *result = [loader load:file->path];
            VibeBenchComponentsRequire(result != nil && loader.isComplete
                                       && [result.unfiledResults[@"bench.channels.bands"] unsignedIntegerValue] > 0,
                                       "columns load failed");
        });
    }
}
VIBE_BENCH_COMPONENTS_REGISTER(VibeBenchComponentsRegisterColumnsChannels)

#endif
