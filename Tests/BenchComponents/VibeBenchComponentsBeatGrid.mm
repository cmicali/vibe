//
//  VibeBenchComponentsBeatGrid.mm
//  VibeBenchComponents
//
//  The waveform pass with the tempo and key analyzers and the beat grid
//  riding it, beside waveform+bpm+key, which is the same pass without the
//  grid. Vibe binds no grid itself, so this and scan_grid are the grid's
//  only users. A version without the grid leaves this file out.
//

#import "VibeBenchComponents.h"

#if __has_include("AudioBeatGridAnalyzer.h") && VIBE_BENCH_COMPONENTS_WAVEFORM_OBSERVERS

#import "AudioAnalysisObservers.h"
#import "AudioWaveform.h"
#import "AudioWaveformLoader.h"

#include <memory>

static void VibeBenchComponentsRegisterBeatGrid(void) {
    for (NSString *name in @[@"mp3-320", @"flac-16-44", @"flac-24-192", @"aac-256", @"mp3-320-48k",
                             @"mp3-320-60min"]) {
        auto file = std::make_shared<VibeBenchComponentsFileState>();
        VibeBenchComponentsAdd("waveform+bpm+key+grid", name.UTF8String, "audio s", [name, file]() -> double {
            file->path = VibeBenchComponentsFile(name);
            return VibeBenchComponentsAudioSeconds(file->path);
        }, [file]() {
            AudioWaveformLoader *loader = VibeBenchComponentsWaveformLoader(YES);
            loader.analysis = (VibeWaveformAnalysis){.observers = @[
                AudioBPMAnalyzer.waveformObserver, AudioKeyAnalyzer.waveformObserver,
                AudioBeatGridAnalyzer.waveformObserver
            ]};
            CodableAudioWaveform *result = [loader load:file->path];
            VibeBenchComponentsRequire(result != nil && loader.isComplete, "waveform load failed");
            VibeBenchComponentsRequire(result.results[AudioBeatGridAnalyzer.waveformObserver.identifier] != nil,
                                       "the grid did not run");
        });
    }
    // The grid alone, on PCM decoded once, as bpm is. It runs a tempo
    // analyzer of its own, so it costs bpm's time and more.
    for (NSString *name in @[@"flac-16-44", @"flac-24-96"]) {
        VibeBenchComponentsAdd("grid", name.UTF8String, "audio s", VibeBenchComponentsPCMPrepare(name), [name]() {
            VibeBenchComponentsPCM *pcm = VibeBenchComponentsDecoded(name);
            AudioBeatGridAnalyzer *analyzer = [[AudioBeatGridAnalyzer alloc] initWithSampleRate:pcm->rate];
            for (NSUInteger at = 0; at < pcm->frames; at += 65536) {
                [analyzer appendMonoSamples:pcm->mono.data() + at frameCount:MIN((NSUInteger)65536, pcm->frames - at)];
            }
            VibeBenchComponentsRequire([analyzer finish].count > 0, "the grid found no grid");
        });
    }
}
VIBE_BENCH_COMPONENTS_REGISTER(VibeBenchComponentsRegisterBeatGrid)

#endif
