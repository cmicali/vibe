#import "FakeTrackMetadata.h"

@implementation FakeTrackMetadata

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _hasTitleTag = title.length > 0;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _key = -1;
    }
    return self;
}

- (void)loadArtIfNeededStillWanted:(BOOL (^)(void))stillWanted completion:(void (^)(VibeImage *))completion {
    self.artStillWanted = stillWanted;
    self.artCompletion = completion;
}

- (void)discardDecodedArt {
    self.discardedArtCount++;
    self.cachedArt = nil;
}

@end
