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
// opening a menu. Its items act on that row. nil when there is no such row.
- (nullable NSMenu *)debugTempoMenuForRow:(NSUInteger)row;
@end

NS_ASSUME_NONNULL_END

#endif
