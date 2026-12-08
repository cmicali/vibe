//
//  DebugInfo.m
//  Vibe
//

#import "DebugInfo.h"
#import "TempoReport.h"
#import "AppDelegate.h"
#import "AppSettings.h"
#import "AppSettings+Mac.h"
#import "AppStats.h"
#import "AudioDevice.h"
#import "AudioDeviceManager.h"
#import "AudioFX.h"
#import "AudioPlayer.h"
#import "AudioPlayer+BitPerfect.h"
#import "AudioPlayer+Devices.h"
#import "AudioTrack.h"
#import "AudioTrackMetadata.h"
#import "CoreAudioUtil.h"
#import "FolderAccessManager.h"
#import "MainPlayerController.h"
#import "NSBundle+BuildInfo.h"
#import "PlaylistController.h"

#if VIBE_DIRECT_DISTRIBUTION
#import "VibeUpdater.h"
#endif
#import <OSLog/OSLog.h>
#import <sys/sysctl.h>

// A bound on the file, not a filter: a long session keeps its newest lines.
static const NSUInteger kVibeDebugInfoMaxLogLines = 100000;

// Cuts a blob stored as a string, not anything a person typed.
static const NSUInteger kVibeDebugInfoMaxStringLength = 2000;

static NSString *VibeSysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) {
        return nil;
    }
    NSMutableData *buffer = [NSMutableData dataWithLength:size];
    if (sysctlbyname(name, buffer.mutableBytes, &size, NULL, 0) != 0) {
        return nil;
    }
    return [NSString stringWithUTF8String:buffer.bytes];
}

static BOOL VibeRunningTranslated(void) {
    int translated = 0;
    size_t size = sizeof(translated);
    return sysctlbyname("sysctl.proc_translated", &translated, &size, NULL, 0) == 0 && translated == 1;
}

static NSString *VibeThermalStateName(NSProcessInfoThermalState state) {
    switch (state) {
        case NSProcessInfoThermalStateNominal:  return @"nominal";
        case NSProcessInfoThermalStateFair:     return @"fair";
        case NSProcessInfoThermalStateSerious:  return @"serious";
        case NSProcessInfoThermalStateCritical: return @"critical";
    }
    return @"unknown";
}

static NSString *VibeGrantedFolderStateName(VibeGrantedFolderState state) {
    switch (state) {
        case VibeGrantedFolderStateActive:      return @"active";
        case VibeGrantedFolderStateRestoring:   return @"restoring";
        case VibeGrantedFolderStateUnavailable: return @"unavailable";
    }
    return @"unknown";
}

// Data goes by size: a bookmark would put an access grant in a file meant for
// sharing.
static id VibeJSONSafe(id value) {
    if ([value isKindOfClass:NSData.class]) {
        return [NSString stringWithFormat:@"<%lu bytes>", (unsigned long)[(NSData *)value length]];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *string = value;
        return string.length <= kVibeDebugInfoMaxStringLength ? string
                : [NSString stringWithFormat:@"%@… (%lu characters)",
                   [string substringToIndex:kVibeDebugInfoMaxStringLength], (unsigned long)string.length];
    }
    if ([value isKindOfClass:NSNumber.class]) {
        return value;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *safe = [NSMutableDictionary dictionary];
        [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id object, BOOL *stop) {
            safe[[key description]] = VibeJSONSafe(object);
        }];
        return safe;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *safe = [NSMutableArray array];
        for (id object in (NSArray *)value) {
            [safe addObject:VibeJSONSafe(object)];
        }
        return safe;
    }
    return [value description] ?: @"";
}

#if VIBE_DIRECT_DISTRIBUTION
// What the updater will actually do, not just what is stored: a Debug build's
// --update-feed and the Info.plist's defaults included.
static NSDictionary *VibeUpdatesDictionary(void) {
    SPUUpdater *updater = [(AppDelegate *)NSApp.delegate updater].controller.updater;
    if (!updater) {
        return @{@"running": @NO};
    }
    return @{
        @"running": @YES,
        @"feed": updater.feedURL.absoluteString ?: @"",
        @"automaticChecks": @(updater.automaticallyChecksForUpdates),
        @"intervalSeconds": @(updater.updateCheckInterval),
        @"lastCheck": updater.lastUpdateCheckDate.description ?: @"",
        @"betaUpdates": @(AppSettings.sharedInstance.receiveBetaUpdates),
    };
}
#endif

static NSDictionary *VibeAppDictionary(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSDate *launched = NSRunningApplication.currentApplication.launchDate;
    return @{
        @"version": bundle.vibeVersionString ?: @"",
        @"git": bundle.vibeGitString ?: @"",
#if DEBUG
        @"configuration": @"Debug",
#else
        @"configuration": @"Release",
#endif
#if defined(__arm64__)
        @"architecture": @"arm64",
#else
        @"architecture": @"x86_64",
#endif
        @"translated": @(VibeRunningTranslated()),
        @"bundlePath": bundle.bundlePath ?: @"",
        @"launched": launched.description ?: @"",
        @"runningSeconds": @(launched ? (NSInteger)-launched.timeIntervalSinceNow : 0),
        @"verboseLogging": @((BOOL)VIBE_VERBOSE_LOGGING),
#if VIBE_DIRECT_DISTRIBUTION
        @"channel": @"direct",
        @"updates": VibeUpdatesDictionary(),
#else
        @"channel": @"app store",
#endif
    };
}

static NSDictionary *VibeSystemDictionary(void) {
    NSProcessInfo *process = NSProcessInfo.processInfo;
    return @{
        @"macOS": process.operatingSystemVersionString ?: @"",
        @"model": VibeSysctlString("hw.model") ?: @"",
        @"cpu": VibeSysctlString("machdep.cpu.brand_string") ?: @"",
        @"memoryGB": @(process.physicalMemory / (1024 * 1024 * 1024)),
        @"thermalState": VibeThermalStateName(process.thermalState),
        @"lowPowerMode": @(process.lowPowerModeEnabled),
        @"appLanguage": NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"",
        @"preferredLanguages": NSLocale.preferredLanguages ?: @[],
        @"locale": NSLocale.currentLocale.localeIdentifier ?: @"",
        @"timeZone": NSTimeZone.localTimeZone.name ?: @"",
    };
}

static NSDictionary *VibePlayerDictionary(MainPlayerController *controller) {
    AudioPlayer *player = controller.audioPlayer;
    NSMutableDictionary *d = [@{
        @"state": player.isPlaying ? @"playing" : player.isPaused ? @"paused" : @"stopped",
        @"loading": @(player.isLoading),
        @"position": @(player.position),
        @"duration": @(player.duration),
        @"outputAudioActive": @(player.outputAudioActive),
        @"gaplessArmed": @(player.isGaplessArmed),
        @"crossfadeMilliseconds": @(player.crossfadeMilliseconds),
        @"declick": @(player.declick),
        @"pitch": @(player.pitch),
        @"requestedOutputDeviceId": @(player.currentlyRequestedAudioDeviceId),
        @"bitPerfect": player.bitPerfectReportDictionary,
    } mutableCopy];
    AudioFX *fx = player.fx;
    if (fx) {
        d[@"fx"] = @{
            @"lowKill": @(fx.lowKillEnabled),
            @"reverbSend": @(fx.reverbSendEnabled),
            @"delaySend": @(fx.delaySendEnabled),
            @"shortDelaySend": @(fx.shortDelaySendEnabled),
        };
    }
    AudioTrack *track = (AudioTrack *)player.currentTrack;
    if (track) {
        AudioTrackMetadata *metadata = track.metadata;
        d[@"track"] = @{
            @"path": track.url.path ?: @"",
            @"fileType": metadata.fileType ?: @"",
            @"sampleRate": metadata.sampleRate ?: @0,
            @"bitrate": metadata.bitrate ?: @0,
            @"duration": @(metadata.duration),
        };
    }
    PlaylistController *playlist = controller.playlistController;
    d[@"playlist"] = @{
        @"count": @(playlist.playlist.count),
        @"currentIndex": @(playlist.currentIndex),
    };
    return d;
}

// Which windows are up is often the answer.
static NSArray *VibeWindowsArray(void) {
    NSMutableArray *windows = [NSMutableArray array];
    for (NSWindow *window in NSApp.windows) {
        if (!window.isVisible) {
            continue;
        }
        [windows addObject:@{
            @"class": NSStringFromClass(window.class),
            @"frame": NSStringFromRect(window.frame),
            @"key": @(window.isKeyWindow),
            @"onScreen": @((BOOL)((window.occlusionState & NSWindowOcclusionStateVisible) != 0)),
        }];
    }
    return windows;
}

NSDictionary<NSString *, id> *VibeDebugInfoSnapshot(MainPlayerController *controller) {
    NSMutableArray *folders = [NSMutableArray array];
    for (VibeGrantedFolder *folder in ((AppDelegate *)NSApp.delegate).folderAccessManager.grantedFolders) {
        [folders addObject:@{@"path": folder.path ?: @"", @"state": VibeGrantedFolderStateName(folder.state)}];
    }
    AppStats *stats = AppStats.sharedInstance;
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults
            persistentDomainForName:NSBundle.mainBundle.bundleIdentifier] ?: @{};
    return @{
        @"app": VibeAppDictionary(),
        @"system": VibeSystemDictionary(),
        @"player": VibePlayerDictionary(controller),
        @"windows": VibeWindowsArray(),
        @"grantedFolders": folders,
        @"stats": @{
            @"filesOpened": @(stats.totalFilesOpened),
            @"foldersOpened": @(stats.totalFoldersOpened),
            @"secondsPlayed": @(stats.totalSecondsPlayed),
        },
        @"settingsAtDefaults": @(AppSettings.sharedInstance.allSettingsAtDefaults),
        // Everything stored, so a setting added later is reported too.
        @"settings": VibeJSONSafe(stored),
    };
}

static NSString *VibeLogLevelName(OSLogEntryLogLevel level) {
    switch (level) {
        case OSLogEntryLogLevelUndefined: return @"-";
        case OSLogEntryLogLevelDebug:     return @"D";
        case OSLogEntryLogLevelInfo:      return @"I";
        case OSLogEntryLogLevelNotice:    return @"N";
        case OSLogEntryLogLevelError:     return @"E";
        case OSLogEntryLogLevelFault:     return @"F";
    }
    return @"?";
}

// Vibe's own, the audio frameworks' (device trouble is reported there), and
// anyone's errors. Without VIBE_VERBOSE_LOGGING Vibe's info and debug lines
// were never stored.
static NSArray<NSString *> *VibeLogLines(NSUInteger *dropped) {
    *dropped = 0;
    NSError *error = nil;
    OSLogStore *store = [OSLogStore storeWithScope:OSLogStoreCurrentProcessIdentifier error:&error];
    OSLogEnumerator *entries = store ? [store entriesEnumeratorWithOptions:0 position:nil
                                                                  predicate:nil error:&error] : nil;
    if (!entries) {
        return @[[NSString stringWithFormat:@"(the log could not be read: %@)", error.localizedDescription]];
    }
    NSDateFormatter *time = [[NSDateFormatter alloc] init];
    time.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    time.dateFormat = @"HH:mm:ss.SSS";
    // The Log* macros' subsystem, which a slotted Debug build changes.
    NSString *subsystem = NSBundle.mainBundle.bundleIdentifier;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (OSLogEntry *entry in entries) {
        if (![entry isKindOfClass:OSLogEntryLog.class]) {
            continue;
        }
        OSLogEntryLog *log = (OSLogEntryLog *)entry;
        BOOL ours = [log.subsystem isEqualToString:subsystem];
        BOOL audio = [log.subsystem hasPrefix:@"com.apple.coreaudio"] || [log.subsystem hasPrefix:@"com.apple.audio"]
                || [log.subsystem hasPrefix:@"com.apple.avfaudio"];
        if (!ours && !audio && log.level < OSLogEntryLogLevelError) {
            continue;
        }
        NSString *source = ours ? log.category
                : [NSString stringWithFormat:@"%@:%@", log.subsystem.length ? log.subsystem : log.sender, log.category];
        [lines addObject:[NSString stringWithFormat:@"%@ %@ [%@] %@", [time stringFromDate:log.date],
                          VibeLogLevelName(log.level), source, log.composedMessage]];
        if (lines.count >= 2 * kVibeDebugInfoMaxLogLines) {
            [lines removeObjectsInRange:NSMakeRange(0, kVibeDebugInfoMaxLogLines)];
            *dropped += kVibeDebugInfoMaxLogLines;
        }
    }
    if (lines.count > kVibeDebugInfoMaxLogLines) {
        NSUInteger excess = lines.count - kVibeDebugInfoMaxLogLines;
        [lines removeObjectsInRange:NSMakeRange(0, excess)];
        *dropped += excess;
    }
    return lines;
}

// One outstanding worker per section, even after timeout, so a hung driver
// cannot accumulate workers across reports.
static NSDictionary *VibeFreshDiagnosticSection(NSString *section, NSDictionary *(^read)(void)) {
    static NSMutableDictionary *completed, *inFlight;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        completed = [NSMutableDictionary dictionary];
        inFlight = [NSMutableDictionary dictionary];
    });
    NSTimeInterval requestedAt = NSDate.date.timeIntervalSince1970;
    dispatch_group_t group;
    @synchronized (completed) {
        group = inFlight[section];
        if (!group) {
            group = dispatch_group_create();
            dispatch_group_enter(group);
            inFlight[section] = group;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                NSDictionary *value;
                @try {
                    NSDictionary *snapshot = read() ?: @{};
                    value = @{@"status": @"fresh", @"capturedAt": @(NSDate.date.timeIntervalSince1970),
                              @"value": snapshot};
                } @catch (NSException *exception) {
                    value = @{@"status": @"failed", @"error": exception.reason ?: @"exception"};
                }
                @synchronized (completed) {
                    completed[section] = value;
                    [inFlight removeObjectForKey:section];
                }
                dispatch_group_leave(group);
            });
        }
    }
    BOOL timedOut = dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) != 0;
    @synchronized (completed) {
        NSMutableDictionary *result = [completed[section] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (timedOut) result[@"status"] = result[@"value"] ? @"timed out; cached" : @"timed out; unavailable";
        result[@"requestedAt"] = @(requestedAt);
        return result;
    }
}

NSString *VibeDebugInfoText(NSDictionary<NSString *, id> *snapshot, AudioPlayer *player) {
    NSMutableDictionary *report = [snapshot mutableCopy];
    NSUInteger dropped = 0;
    NSArray<NSString *> *log = VibeLogLines(&dropped);
    NSDictionary *hardware = VibeFreshDiagnosticSection(@"hardware", ^NSDictionary *{
        NSMutableArray *devices = [NSMutableArray array];
        for (AudioDevice *device in AudioDeviceManager.sharedInstance.cachedOutputDevices) {
            NSMutableDictionary *d = [[CoreAudioUtil diagnosticDescriptionOfDeviceID:(AudioDeviceID)device.deviceId] mutableCopy];
            d[@"systemDefault"] = @(device.isSystemDefault);
            [devices addObject:d];
        }
        return @{@"devices": devices, @"systemDefaultOutputDeviceId": @([CoreAudioUtil systemDefaultOutputDeviceID])};
    });
    NSDictionary *playback = VibeFreshDiagnosticSection(@"player", ^NSDictionary *{
        return player.outputDeviceDiagnosticSnapshot;
    });
    NSDictionary *audioPath = VibeFreshDiagnosticSection(@"audioPath", ^NSDictionary *{
        return @{@"stages": player.audioPathSnapshot};
    });
    report[@"freshDiagnostics"] = @{@"hardware": hardware, @"player": playback, @"audioPath": audioPath};
    report[@"audioPath"] = audioPath[@"value"][@"stages"] ?: @[];
    report[@"outputDevices"] = hardware[@"value"][@"devices"] ?: @[];
    NSMutableDictionary *playerInfo = [report[@"player"] mutableCopy];
    if (playback[@"value"]) [playerInfo addEntriesFromDictionary:playback[@"value"]];
    playerInfo[@"systemDefaultOutputDeviceId"] = hardware[@"value"][@"systemDefaultOutputDeviceId"] ?: NSNull.null;
    report[@"player"] = playerInfo;

    NSData *json = [NSJSONSerialization dataWithJSONObject:report
            options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
              error:NULL];
    NSISO8601DateFormatter *stamp = [[NSISO8601DateFormatter alloc] init];
    stamp.timeZone = NSTimeZone.localTimeZone;
    NSMutableString *text = [NSMutableString stringWithFormat:@"Vibe debug info, saved %@\n\n",
                             [stamp stringFromDate:NSDate.date]];
    [text appendString:json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]
                            : @"(the state could not be encoded)"];
    [text appendFormat:@"\n\n=== Log, this run: %lu lines%@ ===\n", (unsigned long)log.count,
     dropped ? [NSString stringWithFormat:@", %lu older lines dropped", (unsigned long)dropped] : @""];
    [text appendString:[log componentsJoinedByString:@"\n"]];
    [text appendString:@"\n"];
#if DEBUG || VIBE_BETA_DEBUG
    NSString *picks = TempoReport.pickLogText;
    if (picks) {
        [text appendFormat:@"\n=== Tempo picks (tempo-picks.jsonl) ===\n%@", picks];
    }
#endif
    return text;
}
