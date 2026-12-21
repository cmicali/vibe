//
//  AppSettingsInternal.h
//  Vibe
//
//  The seam between AppSettings.m, Mac/AppSettings+Mac.m and
//  Mac/Theme/AppSettings+Themes.m. Only those files and their tests import it.
//

#import "AppSettings.h"

NS_ASSUME_NONNULL_BEGIN

#define SETTING_WAVEFORM_STYLE                      @"Settings.waveformStyle"
#define SETTING_WIDGET_WAVEFORM_STYLE               @"Settings.widgetWaveformStyle"
#define SETTING_WAVEFORM_THEME                      @"Settings.waveformTheme"
#define SETTING_WAVEFORM_CUSTOM_PLAYED_DARK         @"Settings.waveformCustomPlayedColorDark"
#define SETTING_WAVEFORM_CUSTOM_UNPLAYED_DARK       @"Settings.waveformCustomUnplayedColorDark"
#define SETTING_WAVEFORM_CUSTOM_PLAYED_LIGHT        @"Settings.waveformCustomPlayedColorLight"
#define SETTING_WAVEFORM_CUSTOM_UNPLAYED_LIGHT      @"Settings.waveformCustomUnplayedColorLight"
#define SETTING_WAVEFORM_BAND_THEME                 @"Settings.waveformBandTheme"
#define SETTING_WAVEFORM_SPECTRUM_PALETTE           @"Settings.waveformSpectrumPalette"
#define SETTING_WAVEFORM_SPECTRUM_COLORING          @"Settings.waveformSpectrumColoring"
#define SETTING_WAVEFORM_CUSTOM_LOW_DARK            @"Settings.waveformCustomLowColorDark"
#define SETTING_WAVEFORM_CUSTOM_MID_DARK            @"Settings.waveformCustomMidColorDark"
#define SETTING_WAVEFORM_CUSTOM_HIGH_DARK           @"Settings.waveformCustomHighColorDark"
#define SETTING_WAVEFORM_CUSTOM_LOW_LIGHT           @"Settings.waveformCustomLowColorLight"
#define SETTING_WAVEFORM_CUSTOM_MID_LIGHT           @"Settings.waveformCustomMidColorLight"
#define SETTING_WAVEFORM_CUSTOM_HIGH_LIGHT          @"Settings.waveformCustomHighColorLight"
#define SETTING_WAVEFORM_PLAYHEAD_LINE              @"Settings.waveformPlayheadLine"
#define SETTING_WAVEFORM_CENTERED                   @"Settings.waveformCentered"
#define SETTING_WIDGET_WAVEFORM_CENTERED            @"Settings.widgetWaveformCentered"
#define SETTING_FOLDER_OPEN_SORT                    @"Files.folderOpenSort"
#define SETTING_CROSSFADE_MILLISECONDS              @"AudioPlayer.crossfadeMilliseconds"
#define SETTING_PAUSE_AT_TRACK_END                  @"Transport.pauseAtTrackEnd"
#define SETTING_REPEAT_MODE                         @"Transport.repeatMode"
#define SETTING_SHUFFLE_ENABLED                     @"Transport.shuffleEnabled"
#define SETTING_AUDIO_FX_ENABLED                    @"AudioPlayer.fxEnabled"
#define SETTING_ANALYZE_BPM                         @"Audio.analyzeBPM"
#define SETTING_WELCOME_TRACK_SPENT                @"Welcome.trackSpent"
// The player display keys, each under the name its platform shipped.
#if TARGET_OS_OSX
#define SETTING_SHOW_REMAINING_TIME                 @"MainWindow.showRemainingTime"
#define SETTING_SHOW_FILE_INFO                      @"MainWindow.showFileInfo"
#define SETTING_SHOW_SHUFFLE_REPEAT                 @"MainWindow.showShuffleRepeat"
#else
#define SETTING_SHOW_REMAINING_TIME                 @"VibeiOSShowRemainingTime"
#define SETTING_SHOW_FILE_INFO                      @"VibeiOSShowFileInfo"
#define SETTING_SHOW_SHUFFLE_REPEAT                 @"VibeiOSShowShuffleRepeat"
#endif

#if TARGET_OS_OSX

// The theme store's keys. The reset paths in Mac/AppSettings+Mac.m clear
// them too.
#define SETTING_ACTIVE_THEME                        @"Appearance.activeTheme"
#define SETTING_USER_THEMES                         @"Appearance.userThemes"
#define SETTING_CURRENT_THEME                       @"Appearance.currentTheme"

// The display keys predate themes. Themes carried their choices through 1.14,
// and the volume slider's place, showing and labels through 1.16
// (migrateThemeDisplaySettings).
#define SETTING_SHOW_TIME_LABELS                    @"MainWindow.showTimeLabels"
#define SETTING_SHOW_STATUS_ICONS                   @"MainWindow.showStatusIcons"
#define SETTING_PLAYLIST_NUMBER_COLUMN              @"Playlist.showNumberColumn"
#define SETTING_PLAYLIST_ARTWORK_COLUMN             @"Playlist.showArtworkColumn"
#define SETTING_PLAYLIST_DURATION_COLUMN            @"Playlist.showDurationColumn"
#define SETTING_DOCK_ICON                           @"Appearance.dockIcon"
#define SETTING_KEY_NOTATION                        @"Audio.keyNotation"
#define SETTING_KEY_COLORS                          @"Appearance.keyColors"
#define SETTING_SHOW_BPM                            @"Appearance.showBPM"
#define SETTING_SHOW_KEY                            @"Appearance.showKey"
#define SETTING_VOLUME_LOCATION                     @"Appearance.volumeLocation"
#define SETTING_VOLUME_VISIBILITY                   @"Appearance.volumeVisibility"
#define SETTING_SHOW_VOLUME_LABELS                  @"Appearance.showVolumeLabels"

@class AppTheme;

// The macOS half's ivars, which its category cannot declare.
@interface AppSettings () {
    BOOL _stereoToolsUnavailable; // The live output, never saved.
    NSArray<NSDictionary *> *_storedUserThemesCache;
    AppTheme   *_currentTheme;
    // Theme undo history, with the last changed keys for coalescing.
    NSMutableArray<NSDictionary *> *_themeHistory;
    NSUInteger _themeHistoryIndex;
    NSSet<NSString *> *_themeHistoryChangedKeys;
    NSTimeInterval _themeHistoryPushTime;
    BOOL _themeHistoryRestoring;
    // In memory only, so a preview left open at quit reverts.
    NSString   *_windowAppearancePreviewStyle;
}
@end

// The seam both ways: the macOS halves of the shared entry points, implemented
// in Mac/AppSettings+Mac.m and Mac/Theme/AppSettings+Themes.m, and what
// registerDefaults registers, in AppSettings.m. A named category, since an
// extension's methods must be in the primary @implementation.
@interface AppSettings (MacInternal)
- (void)migrateLooseAppearanceSettingsToTheme;
- (void)migrateThemeRecordsToVersion2;
- (void)migrateThemeDisplaySettings;
- (void)registerMacDefaultsInto:(NSMutableDictionary *)defaults;
- (NSDictionary<NSString *, id> *)registeredSettingDefaults;
// The edit funnel with an explicit time, so tests exercise coalescing without
// sleeping.
- (void)currentThemeDidChangeContinuous:(BOOL)continuous atTime:(NSTimeInterval)time;
// The theme store's half of resetToDefaults.
- (void)clearThemeHistory;
- (void)sweepUnreferencedThemeImages;
@end

#endif  // TARGET_OS_OSX

// iOS's half of retiring Wiggle MC, against any defaults so the mac's tests can
// run it; the mac's half is AppTheme's gate (replaceWithRecord:).
@interface AppSettings (WiggleMCMigration)
+ (void)migrateLegacyWiggleMCInDefaults:(NSUserDefaults *)defaults;
@end

NS_ASSUME_NONNULL_END
