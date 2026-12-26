#pragma once
#import <Foundation/Foundation.h>
#include <string>

namespace sukut::bridge {
inline NSString *Text(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

inline NSString *ErrorText(NSString *key) {
    return [NSBundle.mainBundle localizedStringForKey:key value:key table:@"Errors"];
}

// Do not expose arbitrary ADB output, AVFoundation exception reasons, or file paths.
// The English keys in the Arabic table also act as the allowlist on English systems.
inline NSString *KnownMessage(NSString *raw, NSString *fallback) {
    static NSDictionary *messages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"ar.lproj/Errors.strings"];
        messages = [NSDictionary dictionaryWithContentsOfFile:path];
    });
    for (NSString *prefix in @[@"Could not launch Sukut worker", @"Sukut worker did not connect. Keep the phone unlocked and open Sukut, then retry.",
                               @"Could not deactivate Sukut.", @"Could not allow USB access."]) {
        if ([raw hasPrefix:prefix]) return ErrorText(prefix);
    }
    if ([raw containsString:@"INSTALL_FAILED_NO_MATCHING_ABIS"]) return ErrorText(@"This phone needs a compatible arm64 build.");
    if ([raw containsString:@"INSTALL_FAILED_UPDATE_INCOMPATIBLE"]) return ErrorText(@"The signatures differ. Update Sukut from its original store.");
    if ([raw containsString:@"INSTALL_FAILED_VERSION_DOWNGRADE"]) return ErrorText(@"A newer version is already installed.");
    if ([raw isEqual:@"timeout"]) return ErrorText(@"The phone did not respond in time. Unlock it and try again.");
    return ErrorText(messages[raw] ? raw : fallback);
}
}  // namespace sukut::bridge
