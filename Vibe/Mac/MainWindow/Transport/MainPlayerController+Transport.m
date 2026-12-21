//
//  MainPlayerController+Transport.m
//  Vibe
//

#import "MainPlayerController+Transport.h"
#import "MainPlayerControllerInternal.h"
#import "MainPlayerController+NowPlaying.h"
#import "MainPlayerController+Settings.h"
#import "MainPlayerController+Window.h" // waveformViewDidResolveTheme:, the protocol's other half
#import "AppSettings.h"
#import "AppSettings+Mac.h"
#import "AudioPlayer.h"
#import "AudioPlayer+BitPerfect.h"
#import "AudioFX.h"
#import "Formatters.h"
#import "VibeStrings.h"
#import "AudioTrack.h"
#import "PlaylistController.h"
#import "TrackDisplayController.h"
#import "TransportKeyMonitor.h"
#import "TransportMath.h"
#import "DrawnControls.h"
#import "MainPlayerContentView.h"
#import "MenuValidationRules.h"
#import "NowPlayingController.h"
#import "SettingsRules.h"
#import "SymbolButton.h"

// Without a tempo: fixed wall-clock distances that ignore the bar base.

@implementation MainPlayerController (Transport)

- (NSTimeInterval)skipFileSecondsForBars:(double)bars fallbackWallClockSeconds:(NSTimeInterval)wallSeconds {
    return VibeSkipFileSeconds(bars,
                               self.playlistController.currentTrack.bpm,
                               wallSeconds,
                               self.playbackRate);
}

// level 0, 1 or 2: the base distance, twice it or four times it.
- (void)skipLevel:(NSUInteger)level forward:(BOOL)forward {
    NSTimeInterval seconds = [self skipFileSecondsForBars:VibeSkipBars(AppSettings.sharedInstance.skipBaseBars, level)
                                 fallbackWallClockSeconds:VibeSkipWallClockSeconds(level)];
    [self skipByFileSeconds:forward ? seconds : -seconds];
}

- (IBAction)skipForward:(nullable id)sender {
    [self skipLevel:0 forward:YES];
}

- (IBAction)skipForwardMore:(nullable id)sender {
    [self skipLevel:1 forward:YES];
}

- (IBAction)skipForwardMost:(nullable id)sender {
    [self skipLevel:2 forward:YES];
}

- (IBAction)skipBack:(nullable id)sender {
    [self skipLevel:0 forward:NO];
}

- (IBAction)skipBackMore:(nullable id)sender {
    [self skipLevel:1 forward:NO];
}

- (IBAction)skipBackMost:(nullable id)sender {
    [self skipLevel:2 forward:NO];
}

- (void)skipByFileSeconds:(NSTimeInterval)fileDelta {
    // Stopped leaves the finished file open, so duration alone looks seekable
    // with no voice. Validation mirrors this. The keys go through validation,
    // and only the debug verbs bypass it.
    if (!self.playlistController.currentTrack || self.audioPlayer.isStopped) {
        return;
    }
    NSTimeInterval duration = self.audioPlayer.duration;
    if (duration <= 0) {
        return; // Nothing seekable yet (loading, or no file open).
    }
    NSTimeInterval target = self.audioPlayer.position + fileDelta;
    if (target >= duration) {
        // As a natural end would, through didFinishPlaying:.
        [self.audioPlayer finishCurrentTrack];
        return;
    }
    if (target < 0) {
        target = 0; // Skipping before the start seeks to the beginning.
    }
    [self.audioPlayer seekToPosition:target];
}

#pragma mark - Performance effects (bare-key taps/holds; see TransportKeyMonitor)

// Written against the pass-throughs, so a menu toggle and a bare-key tap are
// the same flip.

- (IBAction)toggleLowKill:(nullable id)sender {
    self.lowKillActive = !self.lowKillActive;
}

- (IBAction)toggleLowKillBoost:(nullable id)sender {
    self.lowKillBoostActive = !self.lowKillBoostActive;
}

- (IBAction)toggleReverbSend:(nullable id)sender {
    self.reverbSendActive = !self.reverbSendActive;
}

- (IBAction)toggleDelaySend:(nullable id)sender {
    self.delaySendActive = !self.delaySendActive;
}

- (IBAction)toggleShortDelaySend:(nullable id)sender {
    self.shortDelaySendActive = !self.shortDelaySendActive;
}

- (BOOL)lowKillActive {
    return self.audioPlayer.fx.lowKillEnabled;
}

- (void)setLowKillActive:(BOOL)active {
    self.audioPlayer.fx.lowKillEnabled = active;
    [self updateFXIndicators];
}

- (BOOL)lowKillBoostActive {
    return self.audioPlayer.fx.lowKillBoostActive;
}

- (void)setLowKillBoostActive:(BOOL)active {
    self.audioPlayer.fx.lowKillBoostActive = active;
    [self updateFXIndicators];
}

- (BOOL)reverbSendActive {
    return self.audioPlayer.fx.reverbSendEnabled;
}

- (void)setReverbSendActive:(BOOL)active {
    self.audioPlayer.fx.reverbSendEnabled = active;
    [self updateFXIndicators];
}

- (BOOL)delaySendActive {
    return self.audioPlayer.fx.delaySendEnabled;
}

- (void)setDelaySendActive:(BOOL)active {
    self.audioPlayer.fx.delaySendEnabled = active;
    [self updateFXIndicators];
}

- (BOOL)shortDelaySendActive {
    return self.audioPlayer.fx.shortDelaySendEnabled;
}

- (void)setShortDelaySendActive:(BOOL)active {
    self.audioPlayer.fx.shortDelaySendEnabled = active;
    [self updateFXIndicators];
}

- (void)turnOffFX {
    [_keyMonitor forgetHeldEffectKeys];
    AudioFX *fx = self.audioPlayer.fx;
    fx.lowKillEnabled = NO; // clears the boost too
    fx.reverbSendEnabled = NO;
    fx.delaySendEnabled = NO;
    fx.shortDelaySendEnabled = NO;
    [self updateFXIndicators];
}

// The live flags, not the caller's intent: AudioFX couples them (clearing
// lowKillEnabled clears lowKillBoostActive).
- (void)updateFXIndicators {
    AudioFX *fx = AppSettings.sharedInstance.audioFXAllowed ? self.audioPlayer.fx : nil;
    VibeBitPerfectReport report = self.audioPlayer.bitPerfectReport;
    NSInteger bitPerfect = 0;
    if (report.enabled) {
        bitPerfect = (report.status == VibeBitPerfectStatusActive) ? 2 : 1;
    }
    [self.trackDisplay renderFXState:(VibeFXDisplayState){
        .lowKill      = fx.lowKillEnabled,
        .lowKillBoost = fx.lowKillBoostActive,
        .reverb       = fx.reverbSendEnabled,
        .delay        = fx.delaySendEnabled,
        .shortDelay   = fx.shortDelaySendEnabled,
        .bitPerfect   = bitPerfect,
        .shuffle      = AppSettings.sharedInstance.shuffleEnabled,
        .repeatMode   = AppSettings.sharedInstance.repeatMode,
    }];
    [self.trackDisplay renderBitPerfectToolTip:(bitPerfect == 1 ? [self bitPerfectStatusText] : nil)];
}

- (NSString *)bitPerfectStatusText {
    VibeBitPerfectReport report = self.audioPlayer.bitPerfectReport;
    Formatters *formatters = [Formatters sharedInstance];
    switch (report.status) {
        case VibeBitPerfectStatusOff:
            return STR_SETTINGS_BIT_PERFECT_CAPTION_OFF;
        case VibeBitPerfectStatusIdle:
            return STR_SETTINGS_BIT_PERFECT_IDLE;
        case VibeBitPerfectStatusActive: {
            NSString *formatString = report.exclusive ? STR_SETTINGS_BIT_PERFECT_FORMAT_EXCLUSIVE
                    : STR_SETTINGS_BIT_PERFECT_FORMAT;
            NSString *format = [NSString stringWithFormat:formatString,
                    [formatters sampleRateString:report.sampleRate],
                    [formatters decimalString:report.sourceBits fractionDigits:0]];
            return [NSString stringWithFormat:STR_SETTINGS_BIT_PERFECT_ACTIVE, format];
        }
        case VibeBitPerfectStatusRateUnsupported:
            return [NSString stringWithFormat:STR_SETTINGS_BIT_PERFECT_RATE_UNSUPPORTED,
                    [formatters sampleRateString:report.sampleRate]];
        case VibeBitPerfectStatusSwitchFailed:
            return STR_SETTINGS_BIT_PERFECT_SWITCH_FAILED;
        case VibeBitPerfectStatusChannelConversion:
            return STR_SETTINGS_BIT_PERFECT_CHANNELS;
        case VibeBitPerfectStatusDepthInsufficient:
            return STR_SETTINGS_BIT_PERFECT_DEPTH;
        case VibeBitPerfectStatusMuted:
            return STR_SETTINGS_BIT_PERFECT_MUTED;
        case VibeBitPerfectStatusVolumeScaled:
            if (report.balance != 0.5f) {
                return STR_SETTINGS_BIT_PERFECT_BALANCE;
            }
            if (report.softwareVolume < 1.0f) {
                return [NSString stringWithFormat:STR_SETTINGS_BIT_PERFECT_VOLUME,
                        [formatters decimalString:report.softwareVolume * 100 fractionDigits:0]];
            }
            return [NSString stringWithFormat:STR_SETTINGS_BIT_PERFECT_PLAYER_VOLUME,
                    [formatters decimalString:report.playerVolume * 100 fractionDigits:0]];
        case VibeBitPerfectStatusExclusiveRefused:
            return STR_SETTINGS_BIT_PERFECT_EXCLUSIVE_REFUSED;
        case VibeBitPerfectStatusSourceLossy:
            return STR_SETTINGS_BIT_PERFECT_LOSSY;
        // Vibe's rows carry no file gain, so the player never reports it.
        case VibeBitPerfectStatusFileGain:
            break;
    }
    return @"";
}

#pragma mark - Modes, pitch and volume

- (IBAction)setPitchRange:(id)sender {
    if ([sender isKindOfClass:[NSMenuItem class]]) {
        NSMenuItem *item = sender;
        AppSettings.sharedInstance.pitchRange = [item.identifier isEqualToString:kVibeMenuPitchRange16] ? 16 : 8;
        [self applySettingsLiveEffects:VibeSettingsLiveEffectPitchRange];
    }
}

- (IBAction)toggleShuffle:(nullable id)sender {
    AppSettings *settings = AppSettings.sharedInstance;
    settings.shuffleEnabled = !settings.shuffleEnabled;
    [self applySettingsLiveEffects:VibeSettingsLiveEffectEndOfTrack];
}

- (IBAction)cycleRepeatMode:(nullable id)sender {
    AppSettings *settings = AppSettings.sharedInstance;
    settings.repeatMode = VibeRepeatModeAfter(settings.repeatMode);
    [self applySettingsLiveEffects:VibeSettingsLiveEffectEndOfTrack];
}

- (IBAction)selectRepeatMode:(nullable id)sender {
    NSString *identifier = [sender isKindOfClass:NSMenuItem.class] ? ((NSMenuItem *)sender).identifier : nil;
    AppSettings.sharedInstance.repeatMode = VibeRepeatModeForMenuIdentifier(identifier);
    [self applySettingsLiveEffects:VibeSettingsLiveEffectEndOfTrack];
}

// TRAP: a Stopped player must not prefetch. It may retain the finished file,
// but re-parking a successor after a list edit or mode change opens another. On a cloud folder that is an unasked download. A new play
// prefetches at its start anyway.
- (void)prefetchSuccessor {
    if (self.audioPlayer.isStopped) {
        return;
    }
    [self.audioPlayer prefetchTrack:self.playlistController.trackEndSuccessor];
}

// The model and the system's controls, which show the same modes.
- (void)pushTransportModesToPlaylist {
    AppSettings *settings = AppSettings.sharedInstance;
    [self.playlistController setRepeatMode:settings.repeatMode shuffleEnabled:settings.shuffleEnabled
                           pauseAtTrackEnd:settings.pauseAtTrackEnd];
    [self.nowPlayingController updateShuffleEnabled:settings.shuffleEnabled
                                         repeatMode:settings.repeatMode
                                          available:YES];
}

- (void)applyEndOfTrackAction {
    [self pushTransportModesToPlaylist];
    // nil unschedules an armed splice, so a mid-track switch to Pause does not
    // advance anyway; a new successor replaces one armed before a repeat or
    // shuffle change.
    [self prefetchSuccessor];
    // Next's availability and the codec line's glyphs follow the modes, on
    // screen and in Now Playing.
    self.nextButton.enabled = self.playlistController.hasNextTrack;
    [self updateFXIndicators];
    [self updateNowPlaying];
}

- (void)applyPitchRange {
    float range = (float)AppSettings.sharedInstance.pitchRange;
    self.audioPlayer.maxPitch = range;
    _pitchPanel.maxPitch = range;
    // A narrower range clamps the pitch.
    _pitchPanel.pitch = self.audioPlayer.pitch;
    [self updateRateDependentUI];
    // No gesture end publishes the clamped duration.
    [self updateNowPlaying];
}

// Cheap enough for every fader tick, unlike updateUI. No Now Playing publish,
// an XPC round trip a rate change always dirties: a gesture publishes once at
// its end, and the other callers publish for themselves.
- (void)updateRateDependentUI {
    [self.trackDisplay renderTotalDuration:self.audioPlayer.duration
                                      rate:self.playbackRate
                                     state:[self headerState]];
    [self effectiveTempoDidChange];
    [self syncUITimerRate];
    [self updatePlaybackUI];
}

- (void)pitchControlPanel:(PitchControlPanel *)panel didChangePitch:(float)pitch {
    self.audioPlayer.pitch = pitch;
    [self updateRateDependentUI]; // the update timer is off while paused
}

- (void)pitchControlPanelDidEndAdjusting:(PitchControlPanel *)panel {
    [self updateNowPlaying];
}

- (void)pitchControlPanelDidClickHeader:(PitchControlPanel *)panel {
    AppSettings *settings = AppSettings.sharedInstance;
    settings.pitchRange = settings.pitchRange == 16 ? 8 : 16;
    [self applySettingsLiveEffects:VibeSettingsLiveEffectPitchRange];
}

// Every tick of a drag, and once at the release. The slider moved itself and
// the control is on. So the player, the percentage and the drag's hover hold
// are all that follow.
- (IBAction)volumeChanged:(VibeSlider *)sender {
    AppSettings.sharedInstance.volume = sender.doubleValue;
    self.audioPlayer.volume = (float)AppSettings.sharedInstance.effectiveVolume;
    [self.playerContentView volumeSliderDidMove];
}

- (void)moveVolumeBySteps:(double)steps {
    [self.playerContentView moveVolumeBySteps:steps];
}

#pragma mark - WaveformViewDelegate: the scrub seek

- (void)waveformView:(WaveformView *)waveformView didSeek:(float)percentage {
    [self.audioPlayer seekToPosition:self.audioPlayer.duration * percentage];
}

@end
