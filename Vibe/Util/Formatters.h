//
//  Formatters.h
//  Vibe
//

#import <Foundation/Foundation.h>

@class AudioTrackMetadata;

// MAIN THREAD ONLY: NSDateComponentsFormatter (unlike NSDateFormatter) has no
// documented thread-safety guarantee.
@interface Formatters : NSObject

+ (Formatters *)sharedInstance;

- (NSString *)durationStringFromTimeInterval:(NSTimeInterval)duration;
// Total or remaining wall-clock duration; elapsed is already wall time.
// Invalid arithmetic displays zero.
- (NSString *)durationStringForFileDuration:(NSTimeInterval)duration rate:(double)rate
                         elapsedDisplayTime:(NSTimeInterval)elapsed remaining:(BOOL)remaining;

// Fixed-fraction decimal in the user's locale: "44.1" in en, "44,1" in de.
// Digits are clamped to 0–3.
- (NSString *)decimalString:(double)value fractionDigits:(NSInteger)digits;

// The crossfade setting's readout: "Off" at the declick minimum, else "1.5 s",
// per locale.
- (NSString *)crossfadeString:(NSInteger)milliseconds;

// "44.1 kHz", per locale.
- (NSString *)sampleRateString:(double)hertz;
// "128.0 BPM": the tempo readout both platforms draw.
- (NSString *)bpmString:(double)bpm;
// "128 BPM": the Tempo menu's whole-number tempos.
- (NSString *)wholeBPMString:(double)bpm;

// The one join behind every info line: the non-empty fields, in order, with
// the " | " separator. Layout punctuation, not prose, so never localized.
- (NSString *)infoLineFromFields:(NSArray<NSString *> *)fields;
// "128.0 BPM | 8A", either alone, or empty. A bpm of 0 or less is no tempo.
// The key is always the LAST field: the mac colors it as the line's suffix.
- (NSString *)tempoLineWithBPM:(double)bpm keyText:(NSString *)keyText;
// The codec line both screens render: file type, bitrate (lossy only) and
// sample rate, each only when present (a zero rate is stored as nil). A DSD
// rate reads as its name, "DSD64" to "DSD512". Empty with no fileType, so an
// unscanned track's nil metadata reads as empty.
- (NSString *)fileInfoLineForMetadata:(AudioTrackMetadata *)metadata;

// The pitch readout: "+3.2%", "−3.2%" (U+2212), "0.0%", per locale.
- (NSString *)signedPercentString:(double)percent;

// The gain readout: "+3.5", "−6", "0".
- (NSString *)signedDecimalString:(double)value;

// A 0-1 fraction as a whole, unsigned percentage per locale, for spoken
// slider values; out-of-range input clamps.
- (NSString *)percentString:(double)fraction;

// Grouped: "1,234" in en, "1.234" in de.
- (NSString *)countString:(unsigned long long)count;

// At most two units, localized: "3 days, 4 hours".
- (NSString *)spelledDurationString:(NSTimeInterval)duration;

@end
