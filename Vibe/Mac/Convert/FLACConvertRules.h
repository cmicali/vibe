//
//  FLACConvertRules.h
//  Vibe
//
//  The Convert to FLAC eligibility and naming rules: pure functions of their
//  inputs — no track, no file system, no controller.
//

#import <Foundation/Foundation.h>

#import "AudioFileFormat.h"

NS_ASSUME_NONNULL_BEGIN

// Use the extension only until metadata arrives. AIFF-C needs a sniffed
// type because it can carry compressed audio.
static inline BOOL VibeTrackIsConvertibleToFLAC(VibeAudioFileFormat _Nullable fileType,
                                                NSString *_Nullable ext) {
    if (fileType.length) {
        return [fileType isEqualToString:VibeAudioFileFormatWAV] ||
               [fileType isEqualToString:VibeAudioFileFormatAIFF];
    }
    NSString *e = ext.lowercaseString;
    return [e isEqualToString:@"wav"] || [e isEqualToString:@"wave"] || [e isEqualToString:@"bwf"] ||
           [e isEqualToString:@"aif"] || [e isEqualToString:@"aiff"];
}

// The FLAC that would sit beside the source: foo.wav becomes foo.flac, and a
// dotted basename keeps every component but the last one.
static inline NSString *VibeFLACDestinationName(NSString *sourceLastPathComponent) {
    NSString *base = sourceLastPathComponent.stringByDeletingPathExtension;
    // A dotfile has no extension to delete, and appending to an empty string
    // would yield a bare ".flac" that collides with every other conversion in
    // the folder.
    if (base.length == 0) {
        base = sourceLastPathComponent;
    }
    NSString *destination = [base stringByAppendingPathExtension:@"flac"];
    return destination ?: [base stringByAppendingString:@".flac"];
}

NS_ASSUME_NONNULL_END
