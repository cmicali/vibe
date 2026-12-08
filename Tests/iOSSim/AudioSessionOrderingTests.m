#import <AVFAudio/AVFAudio.h>
#import <XCTest/XCTest.h>
#import "AudioSessionController.h"

// Exercise the controller and its queues without changing the host's session.
@interface AudioSessionController (OrderingTest)
- (void)handleInterruption:(NSNotification *)note;
@end

@interface RecordingAudioSession : AudioSessionController
@property (nonatomic) NSUInteger activations;
@property (nonatomic) NSUInteger releases;
@end
@implementation RecordingAudioSession
- (BOOL)activateSession {
    XCTAssertFalse(NSThread.isMainThread);
    self.activations++;
    return YES;
}
- (void)deactivateSession {
    XCTAssertFalse(NSThread.isMainThread);
    self.releases++;
}
@end

@interface AudioSessionOrderingTests : XCTestCase <AudioSessionControllerDelegate>
@end
@implementation AudioSessionOrderingTests {
    dispatch_queue_t _queue;
    RecordingAudioSession *_session;
    NSUInteger _resumes;
}

- (void)setUp {
    [super setUp];
    _queue = dispatch_queue_create("audio.session.ordering.test", DISPATCH_QUEUE_SERIAL);
    _session = [[RecordingAudioSession alloc] initWithDelegate:self playbackQueue:_queue];
    [NSNotificationCenter.defaultCenter removeObserver:_session];
    dispatch_suspend(_queue);
}

- (void)runQueuedWork {
    XCTestExpectation *done = [self expectationWithDescription:@"session queue and main delivery"];
    dispatch_async(_queue, ^{
        dispatch_async(dispatch_get_main_queue(), ^{ [done fulfill]; });
    });
    dispatch_resume(_queue);
    [self waitForExpectations:@[done] timeout:5];
}

- (void)sendInterruption:(AVAudioSessionInterruptionType)type {
    NSDictionary *info = @{AVAudioSessionInterruptionTypeKey: @(type),
        AVAudioSessionInterruptionOptionKey: @(AVAudioSessionInterruptionOptionShouldResume)};
    [_session handleInterruption:[NSNotification notificationWithName:AVAudioSessionInterruptionNotification
                                                                object:nil userInfo:info]];
}

- (void)testLateEnginePauseDoesNotCancelInterruptionResume {
    [self sendInterruption:AVAudioSessionInterruptionTypeBegan];
    [self sendInterruption:AVAudioSessionInterruptionTypeEnded];
    [_session deactivateWhenIdle];
    [self runQueuedWork];
    XCTAssertEqual(_session.activations, 1u);
    XCTAssertEqual(_resumes, 1u);
    XCTAssertEqual(_session.releases, 0u);
}

- (void)testExplicitPauseWinsOverPendingResume {
    [self sendInterruption:AVAudioSessionInterruptionTypeBegan];
    [self sendInterruption:AVAudioSessionInterruptionTypeEnded];
    [_session userRequestedSilence];
    [self runQueuedWork];
    XCTAssertEqual(_resumes, 0u);
    XCTAssertEqual(_session.releases, 1u);
}

- (void)testNewPlaySupersedesQueuedReleaseAndActivationPrecedesOutput {
    [_session deactivateWhenIdle];
    [_session requestActivation];
    dispatch_async(_queue, ^{
        XCTAssertEqual(self->_session.activations, 1u);
        XCTAssertEqual(self->_session.releases, 0u);
    });
    [self runQueuedWork];
}

- (BOOL)audioSessionShouldPause:(AudioSessionController *)controller { return YES; }
- (void)audioSessionShouldResume:(AudioSessionController *)controller { ++_resumes; }
- (BOOL)audioSessionOutputIsIdle:(AudioSessionController *)controller { return YES; }
- (void)audioSessionShouldRecoverOutput:(AudioSessionController *)controller {}
- (void)audioSessionDidReceiveMediaServicesReset:(AudioSessionController *)controller {}
- (void)audioSessionOutputRouteDidChange:(AudioSessionController *)controller {}
@end
