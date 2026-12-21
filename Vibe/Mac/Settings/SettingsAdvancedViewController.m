//
//  SettingsAdvancedViewController.m
//  Vibe
//

#import "SettingsAdvancedViewController.h"
#import "AppSettings.h"
#import "AppSettings+Mac.h"
#import "AudioPlayer.h"
#import "AudioTrackMetadataCache.h"
#import "AudioWaveformCache.h"
#import "DebugInfo.h"
#import "Formatters.h"
#import "MainPlayerController+Settings.h"
#import "MainPlayerController+Window.h"
#import "NSBundle+BuildInfo.h"
#import "OutputDevicesMenuController.h"
#import "SettingsRules.h"
#import "TempoReport.h"
#import "VibeStrings.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#if VIBE_DIRECT_DISTRIBUTION
#import "AppDelegate.h"
#import "VibeUpdater.h"
#endif

static const CGFloat kAdvancedPopUpWidth = 200;


@implementation SettingsAdvancedViewController {
    NSPopUpButton *_refreshRatePopUp;
    VibeSwitch *_allowBitPerfectAnyDeviceSwitch;
    NSButton *_resetButton;
    NSTextField *_cacheSizeValue;
    NSButton *_clearCacheButton;
    NSButton *_debugInfoButton;
    // Beta and debug builds only. The report running, or nil.
    NSButton *_tempoReportButton;
    NSProgress *_tempoReport;
    // Drops an older, larger reply landing after Clear Cache.
    NSUInteger _usageRequestGeneration;
    // Keyed by the player's stage name.
    NSDictionary<NSString *, NSTextField *> *_audioPathValues;
    dispatch_source_t _audioPathTimer;
    NSUInteger _audioPathGeneration;
    BOOL _audioPathInFlight;
    // Release builds hide the Audio group until kVibeAudioPathRevealClicks quick
    // clicks on the Version row, for the session. Hidden, it takes no snapshot
    // and runs no timer.
    SettingsSectionView *_audioSection;
    BOOL _audioPathShown;
    NSUInteger _versionClicks;
    NSTimeInterval _lastVersionClick;
}

- (instancetype)initWithPlayerController:(MainPlayerController *)playerController
                             effectsSink:(void (^)(NSUInteger))sink {
    self = [super initWithEffectsSink:sink];
    if (self) {
        _playerController = playerController;
    }
    return self;
}

- (void)loadView {
    _refreshRatePopUp = [self popUpButtonWithWidth:kAdvancedPopUpWidth
                                            action:@selector(refreshRateChanged:)];
    NSArray<NSString *> *rateTitles = @[STR_SETTINGS_REFRESH_RATE_LOW,
                                        STR_SETTINGS_REFRESH_RATE_NORMAL,
                                        STR_SETTINGS_REFRESH_RATE_HIGH];
    NSAssert(rateTitles.count == kVibeUIUpdateHzCapPresetCount,
             @"Every refresh-rate preset needs a title");
    for (size_t i = 0; i < kVibeUIUpdateHzCapPresetCount; i++) {
        [_refreshRatePopUp addItemWithTitle:rateTitles[i]];
        _refreshRatePopUp.lastItem.tag = kVibeUIUpdateHzCapPresets[i];
    }

    _allowBitPerfectAnyDeviceSwitch = [self switchWithAction:@selector(allowBitPerfectAnyDeviceChanged:)];

    _resetButton = [NSButton buttonWithTitle:STR_SETTINGS_RESET_DEFAULTS
                                      target:self action:@selector(confirmResetSettings:)];
    _cacheSizeValue = [self valueLabel];
    _clearCacheButton = [NSButton buttonWithTitle:STR_SETTINGS_CLEAR_CACHE
                                           target:self action:@selector(clearCache:)];
    _debugInfoButton = [NSButton buttonWithTitle:STR_SETTINGS_DEBUG_INFO_SAVE
                                          target:self action:@selector(saveDebugInfo:)];
    NSArray<NSArray<NSString *> *> *audioStages = @[
        @[@"source", STR_SETTINGS_AUDIO_PATH_SOURCE], @[@"decode", STR_SETTINGS_AUDIO_PATH_DECODE],
        @[@"bus", STR_SETTINGS_AUDIO_PATH_BUS], @[@"varispeed", STR_SETTINGS_AUDIO_PATH_PITCH],
        @[@"fx", STR_SETTINGS_AUDIO_PATH_FX], @[@"meter", STR_SETTINGS_AUDIO_PATH_METER],
        @[@"output", STR_SETTINGS_AUDIO_PATH_OUTPUT], @[@"device", STR_SETTINGS_AUDIO_PATH_DEVICE],
    ];
    NSMutableDictionary<NSString *, NSTextField *> *audioValues = [NSMutableDictionary dictionary];
    NSMutableArray<SettingsRowView *> *audioRows = [NSMutableArray array];
    for (NSArray<NSString *> *stage in audioStages) {
        NSTextField *value = [self audioPathValueLabel];
        audioValues[stage[0]] = value;
        [audioRows addObject:[SettingsRowView rowWithTitle:stage[1] control:value]];
    }
    _audioPathValues = audioValues;
#if DEBUG
    _audioPathShown = YES;
#else
    _audioPathShown = NO;
#endif
    _audioSection = [SettingsSectionView sectionWithHeader:STR_SETTINGS_AUDIO_PATH_SECTION rows:audioRows];
    _audioSection.hidden = !_audioPathShown;
    SettingsRowView *versionRow = [SettingsRowView rowWithTitle:STR_SETTINGS_VERSION_LABEL
                                                        control:[self valueLabelWithString:NSBundle.mainBundle.vibeVersionString]];
    [versionRow addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(versionRowClicked:)]];

    NSMutableArray<SettingsRowView *> *buildRows = [NSMutableArray arrayWithArray:@[
        versionRow,
        [SettingsRowView rowWithTitle:STR_SETTINGS_GIT_LABEL
                              control:[self valueLabelWithString:NSBundle.mainBundle.vibeGitString]],
        [SettingsRowView rowWithTitle:STR_SETTINGS_LANGUAGE_LABEL
                              control:[self valueLabelWithString:[self currentLanguageText]]],
        [SettingsRowView rowWithTitle:STR_SETTINGS_LANGUAGES_LABEL
                              control:[self availableLanguagesLabel]],
        [SettingsRowView rowWithTitle:STR_SETTINGS_DEBUG_INFO_LABEL
                              caption:STR_SETTINGS_DEBUG_INFO_CAPTION control:_debugInfoButton],
    ]];
#if DEBUG || VIBE_BETA_DEBUG
    _tempoReportButton = [NSButton buttonWithTitle:STR_SETTINGS_TEMPO_REPORT_CHOOSE
                                            target:self action:@selector(tempoReportClicked:)];
    [buildRows addObject:[SettingsRowView rowWithTitle:STR_SETTINGS_TEMPO_REPORT_LABEL
                                               caption:STR_SETTINGS_TEMPO_REPORT_CAPTION control:_tempoReportButton]];
#endif

    [self loadPaneWithSections:@[
        [SettingsSectionView sectionWithHeader:STR_SETTINGS_BUILD_SECTION rows:buildRows],
        [SettingsSectionView sectionWithHeader:STR_SETTINGS_ENGINE_SECTION rows:@[
            [SettingsRowView rowWithTitle:STR_SETTINGS_REFRESH_RATE_LABEL control:_refreshRatePopUp],
            [SettingsRowView rowWithTitle:STR_SETTINGS_ALLOW_BIT_PERFECT_ANY_DEVICE
                                  caption:STR_SETTINGS_ALLOW_BIT_PERFECT_ANY_DEVICE_CAPTION
                                  control:_allowBitPerfectAnyDeviceSwitch],
        ]],
        [SettingsSectionView sectionWithHeader:STR_SETTINGS_MAINTENANCE_SECTION rows:@[
            [SettingsRowView rowWithTitle:STR_SETTINGS_CACHE_LABEL caption:STR_SETTINGS_CACHE_CAPTION
                                 controls:@[_cacheSizeValue, _clearCacheButton]],
            [SettingsRowView rowWithTitle:STR_SETTINGS_RESET_LABEL control:_resetButton],
        ]],
        _audioSection,
    ]];
}

- (void)dealloc {
    [self stopAudioPathTimer];
}

// The debug readout is not a setting, and hidden it is not there at all.
- (BOOL)isRowSearchable:(SettingsRowView *)row {
    return [super isRowSearchable:row] && ![row isDescendantOf:_audioSection];
}

#pragma mark - The audio path

// One line whatever the stage reports, so a change costs the label's own
// layout and never a pane solve.
- (NSTextField *)audioPathValueLabel {
    NSTextField *label = [self valueLabel];
    label.alignment = NSTextAlignmentRight;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label.widthAnchor constraintLessThanOrEqualToConstant:640].active = YES; // the device row's six columns at their longest
    return label;
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self refreshAudioPath];
    [self startAudioPathTimer];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopAudioPathTimer];
}

- (void)versionRowClicked:(NSClickGestureRecognizer *)recognizer {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    _versionClicks = VibeAudioPathRevealClickCount(_versionClicks, now - _lastVersionClick);
    _lastVersionClick = now;
    if (_audioPathShown || _versionClicks < kVibeAudioPathRevealClicks) {
        return;
    }
    _audioPathShown = YES;
    _audioSection.hidden = NO;
    [self refreshAudioPath];
    [self startAudioPathTimer];
    [self paneContentDidChange];
}

- (void)startAudioPathTimer {
    if (_audioPathTimer || !_audioPathShown) {
        return;
    }
    _audioPathTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_audioPathTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC, NSEC_PER_SEC / 4);
    __weak __typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_audioPathTimer, ^{ [weakSelf refreshAudioPath]; });
    dispatch_resume(_audioPathTimer);
}

- (void)stopAudioPathTimer {
    if (_audioPathTimer) {
        dispatch_source_cancel(_audioPathTimer);
        _audioPathTimer = nil;
    }
}

static NSString *VibeAudioPathJoin(NSArray<NSString *> *parts) {
    return [parts componentsJoinedByString:VibeNotLocalized(@" · ")];
}

// A channel description, for the decoder's mixing readout.
static NSString *VibeAudioPathChannels(NSUInteger channels) {
    if (channels == 1) return STR_SETTINGS_AUDIO_PATH_MONO;
    if (channels == 2) return STR_SETTINGS_AUDIO_PATH_STEREO;
    return [NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_CHANNELS, [Formatters.sharedInstance countString:channels]];
}

// A row's channel column.
static NSString *VibeAudioPathChannelCount(NSUInteger channels) {
    return [NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_CHANNEL_COUNT, [Formatters.sharedInstance countString:channels]];
}

static NSString *VibeAudioPathDepth(NSUInteger bits, BOOL isFloat) {
    if (isFloat) return STR_SETTINGS_AUDIO_PATH_FLOAT;
    return [NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_BITS, [Formatters.sharedInstance countString:bits]];
}

// name · rate · depth · channels · status · latency for every stage, each
// column only where the stage has one, so the rows read across.
static NSString *VibeAudioPathRow(NSString *name, NSString *rate, NSString *depth, NSString *channels, NSString *status,
                                  NSNumber *latencySeconds) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *column in @[name ?: @"", rate ?: @"", depth ?: @"", channels ?: @"", status ?: @""]) {
        if (column.length) [parts addObject:column];
    }
    if (latencySeconds != nil) {
        [parts addObject:[NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_MILLISECONDS,
                          [Formatters.sharedInstance decimalString:latencySeconds.doubleValue * 1000 fractionDigits:1]]];
    }
    return VibeAudioPathJoin(parts);
}

// The format the pass-through stages (pitch, effects, meter) carry: the bus's
// while one exists, else the output unit's, which the bus is built at.
static NSDictionary<NSString *, id> *VibeAudioPathOutputUnitFormat(NSArray<NSDictionary<NSString *, id> *> *path) {
    NSDictionary *output = nil;
    for (NSDictionary *stage in path) {
        if ([stage[@"stage"] isEqualToString:@"bus"] && [stage[@"present"] boolValue]) return stage;
        if ([stage[@"stage"] isEqualToString:@"output"]) output = stage;
    }
    return output;
}

// A bypassed stage is a bare Off: nothing passes through it.
- (NSString *)audioPathTextForStage:(NSDictionary<NSString *, id> *)stage inPath:(NSArray<NSDictionary<NSString *, id> *> *)path {
    Formatters *formatters = Formatters.sharedInstance;
    NSString *name = stage[@"stage"];
    NSString *layout = [stage[@"speakerLayout"] isEqual:kVibeSpeakerLayoutSurround51] ? STR_SETTINGS_AUDIO_PATH_SURROUND : nil;
    BOOL present = [stage[@"present"] boolValue];
    NSString *rate = [formatters sampleRateString:[stage[@"sampleRate"] doubleValue]];
    NSDictionary *unitFormat = VibeAudioPathOutputUnitFormat(path);
    NSString *outputUnitRate = [formatters sampleRateString:[unitFormat[@"sampleRate"] doubleValue]];
    NSString *outputUnitChannels = VibeAudioPathChannelCount([unitFormat[@"channels"] unsignedIntegerValue]);
    if ([name isEqualToString:@"source"]) {
        if (!present) return STR_SETTINGS_AUDIO_PATH_NONE;
        NSUInteger bits = [stage[@"bitsPerChannel"] unsignedIntegerValue];
        BOOL isFloat = [stage[@"float"] boolValue];
        return VibeAudioPathRow(stage[@"codec"], rate, bits || isFloat ? VibeAudioPathDepth(bits, isFloat) : nil,
                                layout ?: VibeAudioPathChannelCount([stage[@"channels"] unsignedIntegerValue]), nil, nil);
    }
    if ([name isEqualToString:@"decode"]) {
        if (!present) return STR_SETTINGS_AUDIO_PATH_NONE;
        NSMutableArray<NSString *> *status = [NSMutableArray array];
        if ([stage[@"read"] isEqualToString:@"direct"]) {
            [status addObject:STR_SETTINGS_AUDIO_PATH_DIRECT];
        }
        if ([stage[@"resampled"] boolValue]) {
            [status addObject:[NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_RESAMPLED,
                               [formatters sampleRateString:[stage[@"fromSampleRate"] doubleValue]],
                               [formatters sampleRateString:[stage[@"toSampleRate"] doubleValue]]]];
        }
        if ([stage[@"mixed"] boolValue]) {
            [status addObject:[NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_MIXED,
                               VibeAudioPathChannels([stage[@"fromChannels"] unsignedIntegerValue]),
                               VibeAudioPathChannels([stage[@"toChannels"] unsignedIntegerValue])]];
        }
        // The decoder's output: the conversion's side when there is one,
        // the file's decoded format when it is read direct.
        return VibeAudioPathRow(nil, [formatters sampleRateString:[stage[@"toSampleRate"] ?: stage[@"sampleRate"] doubleValue]],
                                STR_SETTINGS_AUDIO_PATH_FLOAT,
                                VibeAudioPathChannelCount([stage[@"toChannels"] ?: stage[@"channels"] unsignedIntegerValue]),
                                VibeAudioPathJoin(status), nil);
    }
    if ([name isEqualToString:@"bus"]) {
        if (!present) return STR_SETTINGS_AUDIO_PATH_NONE;
        return VibeAudioPathRow(nil, rate, STR_SETTINGS_AUDIO_PATH_FLOAT, VibeAudioPathChannelCount([stage[@"channels"] unsignedIntegerValue]),
                                [NSString stringWithFormat:STR_SETTINGS_AUDIO_PATH_VOICES,
                                 [formatters countString:[stage[@"liveVoices"] unsignedIntegerValue]]], @0);
    }
    if ([name isEqualToString:@"varispeed"]) {
        if (!present || ![stage[@"engaged"] boolValue]) return STR_SETTINGS_AUDIO_PATH_OFF;
        return VibeAudioPathRow([formatters signedPercentString:[stage[@"pitch"] doubleValue]],
                                outputUnitRate, STR_SETTINGS_AUDIO_PATH_FLOAT, outputUnitChannels, STR_SETTINGS_AUDIO_PATH_ON,
                                @([stage[@"latencySeconds"] doubleValue]));
    }
    if ([name isEqualToString:@"fx"]) {
        if (!present || ![stage[@"connected"] boolValue]) return STR_SETTINGS_AUDIO_PATH_OFF;
        NSDictionary *stages = stage[@"stages"];
        NSMutableArray<NSString *> *active = [NSMutableArray array];
        if ([stages[@"lowKill"][@"active"] boolValue]) [active addObject:STR_MENU_FX_LOW_KILL];
        if ([stages[@"reverb"][@"active"] boolValue]) [active addObject:STR_MENU_FX_REVERB];
        if ([stages[@"delay"][@"active"] boolValue]) [active addObject:STR_MENU_FX_DELAY_8];
        if ([stages[@"shortDelay"][@"active"] boolValue]) [active addObject:STR_MENU_FX_DELAY_16];
        return VibeAudioPathRow(active.count ? [NSListFormatter localizedStringByJoiningStrings:active] : nil,
                                outputUnitRate, STR_SETTINGS_AUDIO_PATH_FLOAT, outputUnitChannels,
                                active.count ? STR_SETTINGS_AUDIO_PATH_ON : STR_SETTINGS_AUDIO_PATH_NOTHING_ACTIVE,
                                @([stage[@"latencySeconds"] doubleValue]));
    }
    if ([name isEqualToString:@"meter"]) {
        if (!present || ![stage[@"inRender"] boolValue]) return STR_SETTINGS_AUDIO_PATH_OFF;
        return VibeAudioPathRow(nil, rate, STR_SETTINGS_AUDIO_PATH_FLOAT, outputUnitChannels, STR_SETTINGS_AUDIO_PATH_ON, @0);
    }
    if ([name isEqualToString:@"output"]) {
        NSString *activity = ![stage[@"running"] boolValue] ? STR_SETTINGS_AUDIO_PATH_IDLE
                : [stage[@"idleStopPending"] boolValue] ? STR_SETTINGS_AUDIO_PATH_WAITING_TO_IDLE : STR_SETTINGS_AUDIO_PATH_RUNNING;
        return VibeAudioPathRow(nil, rate, STR_SETTINGS_AUDIO_PATH_FLOAT, VibeAudioPathChannelCount([stage[@"channels"] unsignedIntegerValue]),
                                activity, stage[@"bufferLatency"]);
    }
    if ([name isEqualToString:@"device"]) {
        if (!present) return STR_SETTINGS_AUDIO_PATH_NONE;
        NSUInteger bits = [stage[@"physicalBitsPerChannel"] unsignedIntegerValue];
        NSUInteger channels = [stage[@"channels"] unsignedIntegerValue]; // the channels driven, not the stream's width
        NSDictionary *bitPerfect = stage[@"bitPerfect"];
        NSMutableArray<NSString *> *status = [NSMutableArray array];
        if ([bitPerfect[@"enabled"] boolValue] && [bitPerfect[@"status"] isEqualToString:@"active"]) [status addObject:STR_SETTINGS_AUDIO_PATH_BIT_PERFECT];
        if ([stage[@"exclusive"] boolValue]) [status addObject:STR_SETTINGS_AUDIO_PATH_HOG];
        return VibeAudioPathRow(stage[@"name"], [formatters sampleRateString:[stage[@"nominalSampleRate"] doubleValue]],
                                bits ? VibeAudioPathDepth(bits, [stage[@"physicalFloat"] boolValue]) : nil,
                                layout ?: (channels ? VibeAudioPathChannelCount(channels) : nil), VibeAudioPathJoin(status), stage[@"latencySeconds"]);
    }
    return @"";
}

// TRAP: never take the snapshot on main. It waits on the player queue, which
// a device rebind or an unresponsive device holds for seconds.
- (void)refreshAudioPath {
    AudioPlayer *player = self.playerController.audioPlayer;
    NSWindow *window = self.view.window;
    // Visible but occluded (behind others, another Space): skip the snapshot.
    if (!player || !_audioPathShown || !window.isVisible || _audioPathInFlight
            || !(window.occlusionState & NSWindowOcclusionStateVisible)) {
        return;
    }
    NSUInteger generation = ++_audioPathGeneration;
    _audioPathInFlight = YES;
    __weak __typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary<NSString *, id> *> *path = player.audioPathSnapshot;
        dispatch_async(dispatch_get_main_queue(), ^{
            __typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf->_audioPathInFlight = NO;
            if (generation == strongSelf->_audioPathGeneration) {
                [strongSelf applyAudioPath:path];
            }
        });
    });
}

- (void)applyAudioPath:(NSArray<NSDictionary<NSString *, id> *> *)path {
    for (NSDictionary *stage in path) {
        NSTextField *label = _audioPathValues[stage[@"stage"]];
        NSString *text = [self audioPathTextForStage:stage inPath:path];
        if (label && ![label.stringValue isEqualToString:text]) {
            label.stringValue = text;
            label.toolTip = text;
        }
    }
}

#pragma mark - Build

// The flag for a language: the region its identifier carries (pt-BR), else
// the one the language is most identified with. nil when neither names one.
static NSString *VibeFlagForLanguage(NSString *language) {
    static NSDictionary<NSString *, NSString *> *regions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regions = @{
            @"bg": @"BG", @"cs": @"CZ", @"da": @"DK", @"de": @"DE",
            @"el": @"GR", @"en": @"US", @"es": @"ES", @"fi": @"FI",
            @"fr": @"FR", @"hr": @"HR", @"hu": @"HU", @"id": @"ID",
            @"it": @"IT", @"ja": @"JP", @"ko": @"KR", @"nb": @"NO",
            @"nl": @"NL", @"pl": @"PL", @"ro": @"RO", @"ru": @"RU",
            @"sk": @"SK", @"sv": @"SE", @"th": @"TH", @"tr": @"TR",
            @"uk": @"UA", @"vi": @"VN", @"zh-Hans": @"CN", @"zh-Hant": @"TW",
        };
    });
    NSString *region = [NSLocale componentsFromLocaleIdentifier:language][NSLocaleCountryCode]
            ?: regions[language];
    if (region.length != 2) {
        return nil;
    }
    UTF32Char indicators[2] = {0x1F1E6 + ([region characterAtIndex:0] - 'A'),
                               0x1F1E6 + ([region characterAtIndex:1] - 'A')};
    return [[NSString alloc] initWithBytes:indicators length:sizeof(indicators)
                                  encoding:NSUTF32LittleEndianStringEncoding];
}

- (NSString *)currentLanguageText {
    NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    NSString *name = [NSLocale.currentLocale localizedStringForLocaleIdentifier:language] ?: language;
    NSString *flag = VibeFlagForLanguage(language);
    return flag ? [NSString stringWithFormat:@"%@ %@", flag, name] : name;
}

// One flag per shipped .lproj, read from the bundle so the row can never
// drift from what the build actually contains.
- (NSTextField *)availableLanguagesLabel {
    NSMutableArray<NSString *> *flags = [NSMutableArray array];
    for (NSString *language in [NSBundle.mainBundle.localizations
            sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([language isEqualToString:@"Base"]) {
            continue;
        }
        NSString *flag = VibeFlagForLanguage(language);
        [flags addObject:flag ?: language];
    }
    NSTextField *label = [NSTextField wrappingLabelWithString:[flags componentsJoinedByString:@" "]];
    label.selectable = NO;
    label.alignment = NSTextAlignmentRight;
    label.preferredMaxLayoutWidth = 240;
    [label.widthAnchor constraintLessThanOrEqualToConstant:240].active = YES;
    return label;
}

- (NSTextField *)valueLabelWithString:(NSString *)string {
    NSTextField *label = [self valueLabel];
    label.stringValue = string;
    return label;
}

- (NSTextField *)valueLabel {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}

- (void)refreshFromSettings {
    // The getter snaps to a preset, so this always matches an item.
    [_refreshRatePopUp selectItemWithTag:AppSettings.sharedInstance.uiUpdateHzCap];
    _allowBitPerfectAnyDeviceSwitch.state = AppSettings.sharedInstance.allowBitPerfectOnAnyDevice
            ? NSControlStateValueOn : NSControlStateValueOff;
    [SettingsRowView setControl:_resetButton enabled:!AppSettings.sharedInstance.atFactoryDefaults];
    _resetButton.toolTip = _resetButton.enabled ? nil : STR_SETTINGS_RESET_AT_DEFAULTS_TIP;
    [self refreshAudioPath];
}

// Measured here and after Clear Cache, never on the key and menu refreshes:
// each walk stats both stores and holds the waveform cache's queue, which the
// next track's waveform waits on.
- (void)viewWillAppear {
    [super viewWillAppear];
    [self refreshCacheSize];
}

#pragma mark - Debug info

// The snapshot is main-only and cheap; everything slow runs off main, so a
// report can be saved in the middle of the stall it is about.
- (void)saveDebugInfo:(id)sender {
    NSSavePanel *panel = [NSSavePanel savePanel];
    NSDateFormatter *stamp = [[NSDateFormatter alloc] init];
    stamp.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    stamp.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    panel.nameFieldStringValue = [NSString stringWithFormat:VibeNotLocalized(@"Vibe Debug Info %@.txt"),
                                  [stamp stringFromDate:NSDate.date]];
    panel.allowedContentTypes = @[UTTypePlainText];
    MainPlayerController *controller = self.playerController;
    NSButton *button = _debugInfoButton;
    [panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        NSURL *url = panel.URL;
        if (response != NSModalResponseOK || !url) {
            return;
        }
        NSDictionary *snapshot = VibeDebugInfoSnapshot(controller);
        AudioPlayer *player = controller.audioPlayer;
        [SettingsRowView setControl:button enabled:NO];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *error = nil;
            BOOL written = [VibeDebugInfoText(snapshot, player) writeToURL:url atomically:YES
                                                                  encoding:NSUTF8StringEncoding error:&error];
            dispatch_async(dispatch_get_main_queue(), ^{
                [SettingsRowView setControl:button enabled:YES];
                if (written) {
                    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
                } else {
                    LogError(@"Debug info: could not write %@: %@", url.path, error);
                    [button.window presentError:error];
                }
            });
        });
    }];
}

#if DEBUG || VIBE_BETA_DEBUG

// A folder, then where to save, then the report in the background. The button
// stops a running report.
- (void)tempoReportClicked:(id)sender {
    if (_tempoReport) {
        [_tempoReport cancel];
        return;
    }
    NSOpenPanel *open = [NSOpenPanel openPanel];
    open.canChooseDirectories = YES;
    open.canChooseFiles = NO;
    open.message = STR_SETTINGS_TEMPO_REPORT_MESSAGE;
    __weak __typeof(self) weakSelf = self;
    [open beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        NSURL *folder = open.URL;
        if (response == NSModalResponseOK && folder) {
            // The open panel's sheet is still closing.
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf saveTempoReportOfFolder:folder];
            });
        }
    }];
}

- (void)saveTempoReportOfFolder:(NSURL *)folder {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = [NSString stringWithFormat:VibeNotLocalized(@"Vibe Tempo Report %@.jsonl"),
                                  folder.lastPathComponent];
    __weak __typeof(self) weakSelf = self;
    [panel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        NSURL *output = panel.URL;
        if (response == NSModalResponseOK && output) {
            [weakSelf startTempoReportOfFolder:folder toURL:output];
        }
    }];
}

- (void)startTempoReportOfFolder:(NSURL *)folder toURL:(NSURL *)output {
    NSButton *button = _tempoReportButton;
    Formatters *formatters = Formatters.sharedInstance;
    __weak __typeof(self) weakSelf = self;
    button.title = [NSString stringWithFormat:STR_SETTINGS_TEMPO_REPORT_STOP,
                    [formatters countString:0], [formatters countString:0]];
    _tempoReport = [TempoReport writeReportOfFolder:folder toURL:output
                                      metadataCache:self.playerController.metadataCache
                                           progress:^(int64_t done, int64_t total) {
        __typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_tempoReport.cancelled) {
            return;
        }
        button.title = [NSString stringWithFormat:STR_SETTINGS_TEMPO_REPORT_STOP,
                        [formatters countString:(unsigned long long)done], [formatters countString:(unsigned long long)total]];
    } completion:^(NSError *error) {
        __typeof(self) strongSelf = weakSelf;
        if (strongSelf) {
            strongSelf->_tempoReport = nil;
        }
        button.title = STR_SETTINGS_TEMPO_REPORT_CHOOSE;
        if (error) {
            LogError(@"Tempo report: could not write %@: %@", output.path, error);
            [button.window presentError:error];
        } else {
            [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[output]];
        }
    }];
}

#endif

#pragma mark - Reset to defaults

// Asks first: nothing here is undoable, and the checkbox is the one way to
// delete custom themes, which a plain reset keeps.
- (void)confirmResetSettings:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = STR_SETTINGS_RESET_CONFIRM_TITLE;
    alert.informativeText = [NSString stringWithFormat:STR_SETTINGS_RESET_CONFIRM_MESSAGE, VibeAppName()];
    [alert addButtonWithTitle:STR_SETTINGS_RESET_CONFIRM_BUTTON];
    [alert addButtonWithTitle:STR_BUTTON_CANCEL];
    NSButton *deleteThemes = [NSButton checkboxWithTitle:STR_SETTINGS_RESET_DELETE_THEMES target:nil action:NULL];
    alert.accessoryView = deleteThemes;
    __weak __typeof(self) weakSelf = self;
    [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) {
            [weakSelf resetSettingsDeletingThemes:deleteThemes.state == NSControlStateValueOn];
        }
    }];
}

// TRAP: reset clears both window-shape settings and no live effect applies
// them, so the window is restored separately or it disagrees with the store
// until the next launch.
- (void)resetSettingsDeletingThemes:(BOOL)deleteThemes {
    if (deleteThemes) {
        [AppSettings.sharedInstance factoryReset];
    } else {
        [AppSettings.sharedInstance resetToDefaults];
    }
    MainPlayerController *player = self.playerController;
    [player applySettingsLiveEffects:VibeSettingsLiveEffectAll];
#if VIBE_DIRECT_DISTRIBUTION
    // Sparkle's check settings went with the rest, and it reschedules only
    // when told.
    [[(AppDelegate *)NSApp.delegate updater].controller.updater resetUpdateCycle];
#endif
    // TRAP: reset cleared the saved device UID while the player keeps the old
    // binding, so mode writes would miss. selectOutputDevice: holds the mode
    // switches disabled until the bind settles; a refused bind reannounces the
    // retained device, restoring its UID.
    [player.devicesMenuController selectOutputDevice:-1];
    [player resetWindowToDefaultShape];
    // Hidden panes resolve layout only; their full refresh waits for appearance.
    for (__kindof NSViewController *pane in self.parentViewController.childViewControllers) {
        if ([pane isKindOfClass:SettingsPaneViewController.class]) {
            [pane resolveLayoutStateFromSettings];
        }
    }
    [self refreshFromSettings];
    [self paneContentDidChange];
}

#pragma mark - Playhead refresh

- (void)refreshRateChanged:(id)sender {
    AppSettings.sharedInstance.uiUpdateHzCap = _refreshRatePopUp.selectedTag;
    [self applyLiveEffects:VibeSettingsLiveEffectUIUpdateRate];
}

- (void)allowBitPerfectAnyDeviceChanged:(id)sender {
    AppSettings.sharedInstance.allowBitPerfectOnAnyDevice = _allowBitPerfectAnyDeviceSwitch.state == NSControlStateValueOn;
    [self applyLiveEffects:VibeSettingsLiveEffectBitPerfectApply];
}

#pragma mark - Cache

- (void)refreshCacheSize {
    MainPlayerController *player = self.playerController;
    NSUInteger generation = ++_usageRequestGeneration;
    __block NSUInteger totalFiles = 0;
    __block unsigned long long totalBytes = 0;
    __block NSUInteger pending = 2;
    __weak __typeof(self) weakSelf = self;
    void (^accumulate)(NSUInteger, unsigned long long) = ^(NSUInteger fileCount, unsigned long long bytes) {
        totalFiles += fileCount;
        totalBytes += bytes;
        if (--pending == 0) {
            [weakSelf renderCacheSizeFiles:totalFiles bytes:totalBytes generation:generation];
        }
    };
    [player.metadataCache diskUsageWithCompletion:accumulate];
    [player.waveformCache diskUsageWithCompletion:accumulate];
}

- (void)renderCacheSizeFiles:(NSUInteger)files bytes:(unsigned long long)bytes generation:(NSUInteger)generation {
    if (generation != _usageRequestGeneration) {
        return;
    }
    Formatters *formatters = Formatters.sharedInstance;
    _cacheSizeValue.stringValue = [NSString stringWithFormat:STR_SETTINGS_CACHE_VALUE,
            [formatters countString:files],
            [formatters decimalString:(double)bytes / (1000.0 * 1000.0) fractionDigits:1]];
}

- (void)clearCache:(id)sender {
    [SettingsRowView setControl:_clearCacheButton enabled:NO];
    MainPlayerController *player = self.playerController;
    __block NSUInteger pending = 2;
    __weak __typeof(self) weakSelf = self;
    // The invalidate completions land on the caches' own queues.
    dispatch_block_t done = ^{
        run_on_main_thread({
            if (--pending == 0) {
                __typeof(self) strongSelf = weakSelf;
                if (strongSelf) {
                    [SettingsRowView setControl:strongSelf->_clearCacheButton enabled:YES];
                    NSTabViewController *tabs = (NSTabViewController *)strongSelf.parentViewController;
                    NSInteger selected = tabs.selectedTabViewItemIndex;
                    BOOL stillSelected = selected >= 0 && selected < (NSInteger)tabs.tabViewItems.count
                            && tabs.tabViewItems[(NSUInteger)selected].viewController == strongSelf;
                    if (stillSelected && strongSelf.view.window.isVisible) {
                        [strongSelf refreshCacheSize];
                    }
                }
            }
        });
    };
    [player.metadataCache invalidateWithCompletion:done];
    [player.waveformCache invalidateWithCompletion:done];
}

@end
