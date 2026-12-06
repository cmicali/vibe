//
//  PlaylistController+Debug.h
//  Vibe
//
//  Declaration-only: the implementation is in the class's own .m, which keeps
//  the shipping header free of #if DEBUG.
//

#if DEBUG

#import "PlaylistController.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistController (Debug)
// The row menu's Tempo submenu as a right-click on `row` builds it, without
// opening a menu: {hidden, items: [{title, state}]}. With `item` at or above
// 0, that submenu item is then sent its action, as a click would.
- (nullable NSDictionary *)debugTempoMenuForRow:(NSUInteger)row pressingItem:(NSInteger)item;
@end

NS_ASSUME_NONNULL_END

#endif
