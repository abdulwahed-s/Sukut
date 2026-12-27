#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, SKAudioState) {
    SKAudioStateStopped, SKAudioStateActive, SKAudioStateRestart, SKAudioStateFailed
};
typedef NS_ENUM(NSInteger, SKRecovery) {
    SKRecoveryRetry, SKRecoveryPermission, SKRecoverySource, SKRecoveryOutput
};

@interface SKAudioReport : NSObject
@property SKAudioState state;
@property SKRecovery recovery;
@property(copy) NSString *message;
@property BOOL heard;
@end

@interface SKRoute : NSObject
@property(copy) NSString *key, *name;
@property int pid;
@end

@interface SKLevels : NSObject
@property int voice, music, background;
@end

typedef void (^SKAudioReply)(SKAudioReport *report);

// Main thread only. Settings are snapshotted before enqueueing session work.
// Superseded requests intentionally drop callbacks. Swift must not await them.
@interface SukutAudio : NSObject
@property NSInteger mode, buffering, cpuSaving, amplification, background;
@property BOOL advanced;
@property NSInteger voice, music, ambience;
@property(copy) NSString *source, *output;
@property int sourcePID;
@property(readonly) SKLevels *levels;
// The same rule for a file that has its own choices.
+ (SKLevels *)levelsForMode:(NSInteger)mode background:(NSInteger)background advanced:(BOOL)advanced
                      voice:(NSInteger)voice music:(NSInteger)music ambience:(NSInteger)ambience
    NS_SWIFT_NAME(levels(mode:background:advanced:voice:music:ambience:));
@property(readonly) NSInteger lockSeconds;
@property(readonly) NSInteger attemptsRemaining;
- (BOOL)unlock:(NSString *)code;
- (void)start:(SKAudioReply)reply NS_SWIFT_UI_ACTOR NS_SWIFT_DISABLE_ASYNC;
- (void)stop:(SKAudioReply)reply NS_SWIFT_UI_ACTOR NS_SWIFT_DISABLE_ASYNC;
- (void)apply:(SKAudioReply)reply NS_SWIFT_UI_ACTOR NS_SWIFT_DISABLE_ASYNC;
- (void)check:(SKAudioReply)reply NS_SWIFT_UI_ACTOR NS_SWIFT_DISABLE_ASYNC;
- (void)routes:(void (^)(NSArray<SKRoute *> *sources, NSArray<SKRoute *> *outputs, NSString *error))reply NS_SWIFT_UI_ACTOR NS_SWIFT_DISABLE_ASYNC;
- (void)shutdown:(void (^)(void))reply NS_SWIFT_UI_ACTOR;
@end
NS_ASSUME_NONNULL_END
