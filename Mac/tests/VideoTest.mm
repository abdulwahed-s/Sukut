// Plays the test clips through SukutVideo and checks what reaches Apple's player.
//   sukut_mac_video_test <engine folder> <folder with clips> [kind...]
// Kinds are clip names such as phone, surround, no-sound, and slow or broken. Needs the stand-in model.
#import <AVFoundation/AVFoundation.h>
#include <cstdio>
#include <vector>
#include "VideoCheck.h"

int main(int count, char** words) {
  @autoreleasepool {
    if (count < 3) return 2;
    NSString* engine = @(words[1]);
    NSString* clips = @(words[2]);
    NSMutableArray<NSString*>* kinds = [NSMutableArray array];
    for (int i = 3; i < count; ++i) [kinds addObject:@(words[i])];
    if (!kinds.count) [kinds addObjectsFromArray:@[@"phone", @"surround", @"two-sounds", @"slow", @"no-sound", @"broken"]];
    __block int bad = 0;
    __block NSUInteger left = kinds.count;
    NSMutableArray* keep = [NSMutableArray array];
    for (NSString* kind in kinds) {  // all at once: each has its own player
      SukutVideo* video = [[SukutVideo alloc] initWithEngineFolder:engine];
      [keep addObject:video];
      NSString* name = [kind isEqual:@"slow"] ? @"phone.mov" : [kind isEqual:@"broken"] ? @"make-clips.sh" : nil;
      for (NSString* file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:clips error:nil]) if ([file.stringByDeletingPathExtension isEqual:kind]) name = file;
      AVURLAsset* asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:[clips stringByAppendingPathComponent:name ?: kind]] options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
      SukutCheckVideo(video, kind, asset, ^(NSString* result) {
        NSDictionary* read = [NSJSONSerialization JSONObjectWithData:[result dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        NSDictionary<NSString*, NSNumber*>* pass = read[@"pass"];
        bool good = pass.count > 0;
        for (NSNumber* each in pass.allValues) good = good && each.boolValue;
        std::printf("%s video %s %s\n", good ? "ok   " : "FAIL ", kind.UTF8String, result.UTF8String);
        std::fflush(stdout);
        bad += !good;
        if (--left == 0) std::exit(bad > 0);
      });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ std::puts("FAIL  time limit"); std::exit(1); });
    CFRunLoopRun();
  }
  return 1;
}
