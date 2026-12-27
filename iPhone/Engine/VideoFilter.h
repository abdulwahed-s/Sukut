// Plays the person's own videos with the music removed. Used by the iPhone and the Mac app.
//
//     let video = SukutVideo(engineFolder: folder)   // the folder with separator.tflite
//     try await video.open(asset)                    // returns when the first sound is filtered
//     controller.player = video.player               // any Apple player view works
//     video.player.play()
//     try await video.save(to: address)              // writes a filtered copy, the original is not changed
//
// Sukut filters ahead of the picture and hands the result to Apple's player, which keeps both in step.
// While filtering is on, a sound that is not ready is silent. The original is never heard.
// Use everything here from the main thread. Files stay on the device and nothing is logged.
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SukutVideoState) {
  SukutVideoStateEmpty,      // no video is open
  SukutVideoStateReady,      // open and paused
  SukutVideoStateWaiting,    // plays, but the filtered sound is not ready yet
  SukutVideoStateFiltering,  // plays with the music removed
  SukutVideoStateOff,        // filtering is off, the original sound plays
  SukutVideoStateSilent,     // the video has no sound
  SukutVideoStateFailed,     // this sound cannot be filtered, so it stays muted
};

extern NSErrorDomain const SukutVideoErrorDomain;
typedef NS_ERROR_ENUM(SukutVideoErrorDomain, SukutVideoError) {
  SukutVideoErrorUnreadable = 1,  // Apple's player cannot open this file
  SukutVideoErrorProtected,       // copy-protected
  SukutVideoErrorEngine,          // the engine did not start or stopped
  SukutVideoErrorNoSound,         // nothing to filter, for saving only
  SukutVideoErrorSameFile,        // the copy would replace the original
  SukutVideoErrorCancelled,
};

NS_SWIFT_UI_ACTOR
@interface SukutVideo : NSObject
@property(nonatomic, readonly) AVPlayer* player;
@property(nonatomic, readonly) SukutVideoState state;
@property(nonatomic, copy, nullable) void (^onState)(SukutVideoState state);
/// YES at first. Changing it works during playback.
@property(nonatomic, getter=isOn) BOOL on;
/// Average engine work for 20 ms of sound, in milliseconds. Above 20 the device cannot keep up.
@property(nonatomic, readonly) double workPer20ms;
/// How often the player asked for sound that was not ready.
@property(nonatomic, readonly) NSUInteger gaps;

- (instancetype)initWithEngineFolder:(NSString*)folder;
/// Levels in decibels, from -100 (mute) to +10. Music Filter is 0, -100, 0. Strict is 0, -100, -100.
- (void)setVoice:(int)voice music:(int)music background:(int)background NS_SWIFT_NAME(setLevels(voice:music:background:));
/// Makes the filtered sound louder, 0 (at first) to +20 dB, in playback and in copies. Loud parts are held back, so nothing clips.
@property(nonatomic) int boost;
/// Opens a video or sound file. A failure has a readable reason.
- (void)openAsset:(AVAsset*)asset completion:(void (^)(NSError* _Nullable error))completion NS_SWIFT_NAME(open(_:completion:));
- (void)close;

/// Writes a filtered copy with the same picture. A video becomes .mov and a sound file becomes .m4a, so use `saveExtension`.
- (void)saveTo:(NSURL*)url progress:(nullable void (^)(double part))progress completion:(void (^)(NSError* _Nullable error))completion NS_SWIFT_NAME(save(to:progress:completion:));
/// The same for one part of the file. `soundOnly` leaves the picture out and writes .m4a. An invalid time means the start or the end of the file.
- (void)saveTo:(NSURL*)url start:(CMTime)start end:(CMTime)end soundOnly:(BOOL)soundOnly progress:(nullable void (^)(double part))progress completion:(void (^)(NSError* _Nullable error))completion NS_SWIFT_NAME(save(to:start:end:soundOnly:progress:completion:));
- (void)cancelSave;
@property(nonatomic, readonly) NSString* saveExtension;

/// For tests: receives what the player gets, on the sound thread. `time` is the place in the video, in seconds.
@property(nonatomic, copy, nullable) void (^heard)(const float* sound, int frames, double rate, double time);
@end

NS_ASSUME_NONNULL_END
