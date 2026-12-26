// Automated checks for VideoFilter, built only for tests (SUKUT_CHECKS). Never part of a finished app.
#ifdef SUKUT_CHECKS
#import "VideoFilter.h"

NS_ASSUME_NONNULL_BEGIN
/// Plays a test video and measures what Sukut gives to Apple's player. Pass no asset when the video is already open.
/// The test clips hold a "voice" that climbs 100 Hz per second from 400 Hz, which shows the place in the video, and "music" at 6 kHz.
/// Kinds: "slow" plays the clip as an iPhone slow-motion video, "no-sound" and "broken" expect that, all others are normal clips.
FOUNDATION_EXPORT void SukutCheckVideo(SukutVideo* video, NSString* kind, AVAsset* _Nullable asset, void (^done)(NSString* json));
NS_ASSUME_NONNULL_END
#endif
