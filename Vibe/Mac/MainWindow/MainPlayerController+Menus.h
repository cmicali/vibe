//
//  MainPlayerController+Menus.h
//  Vibe
//
//  Validation for every item the controller targets (MenuValidationRules.h),
//  and the delegate-built View > Theme submenu and BPM readout's Tempo menu.
//

#import "MainPlayerController.h"

@class AudioTrack;

NS_ASSUME_NONNULL_BEGIN

@interface MainPlayerController (Menus) <NSMenuItemValidation>

- (IBAction)selectTheme:(id)sender;
// The BPM readout's Tempo menu. representedObject is the tempo, 0 for Automatic.
- (IBAction)chooseDisplayedTrackTempo:(NSMenuItem *)sender;
// The one home of a Tempo menu pick, the row menu's and the readout's: it
// stamps every row sounding the track. 0 is Automatic.
- (void)chooseTempo:(float)bpm forTrack:(AudioTrack *)track;

// What choosing the item would do: validated first, sent with the item as
// sender (Size and Pitch Range read its identifier), and only after
// validation, which can swap Convert's action. NO when disabled, hidden,
// unhandled, or a submenu parent.
- (BOOL)performMenuItem:(NSMenuItem *)item;
// Performs the main menu's item with that identifier; the key monitor's one
// way to perform a command it has no special handling for. YES while the item
// is visible, performed or disabled; NO, so the key passes on as unbound,
// when it is hidden or absent.
- (BOOL)performMenuCommandWithIdentifier:(NSString *)identifier;

// The text view with keyboard focus in the key window, a field editor
// included, or nil. ⌘C is Copy File's, which copies this text instead.
- (nullable NSTextView *)focusedTextView;

@end

NS_ASSUME_NONNULL_END
