#import "SukutAudio.h"
#import "Errors.h"
#include "AudioSession.h"
#include "window/AdvancedMixAccess.h"
#include <atomic>
#include <chrono>

using namespace sukut::bridge;
using sukut::mac::AudioSession;
using sukut::mac::Settings;
using sukut::window::AdvancedMixAccess;
using Clock = std::chrono::steady_clock;

@implementation SKRoute
@end
@implementation SKLevels
@end
@implementation SKAudioReport
- (instancetype)init {
    if ((self = [super init])) _message = @"";
    return self;
}
@end

namespace {
int64_t Now() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::system_clock::now().time_since_epoch()).count();
}

void Failure(SKAudioReport *result, NSString *raw) {
    result.state = SKAudioStateFailed;
    // Core Audio may time out waiting for consent before returning a tap.
    if ([raw hasSuffix:@"(268451843)."]) {
        result.recovery = SKRecoveryPermission;
        result.message = ErrorText(@"Sukut received no audio. Check its system audio recording permission.");
        return;
    }
    if ([raw containsString:@"permission"] || [raw containsString:@"Screen & System Audio Recording"]) {
        result.recovery = SKRecoveryPermission;
    } else if ([raw isEqual:@"The selected audio app closed."] || [raw isEqual:@"Choose an app that is playing audio."]) {
        result.recovery = SKRecoverySource;
    } else if ([raw containsString:@"playback device"]) {
        result.recovery = SKRecoveryOutput;
    }
    // CheckStatus appends " (OSStatus)." Preserve only the numeric code.
    NSRange suffix = [raw rangeOfString:@" \\(-?[0-9]+\\)\\.$" options:NSRegularExpressionSearch];
    NSString *key = suffix.location == NSNotFound ? raw : [raw substringToIndex:suffix.location];
    NSString *message = KnownMessage(key, @"Sukut couldn’t filter this sound. Try again.");
    if (suffix.location != NSNotFound) {
        NSString *code = [raw substringWithRange:NSMakeRange(suffix.location + 2, suffix.length - 4)];
        message = [NSString stringWithFormat:@"%@ (⁦%@⁩).", message, code];
    }
    result.message = message;
}

// On Darwin ObjC exceptions can be caught by catch(...). Keep the typed handlers first.
template<class Task> void Guard(SKAudioReport *result, Task task) {
    @try {
        try { task(); }
        catch (const std::exception &e) { Failure(result, Text(e.what())); }
    } @catch (NSException *exception) {
        Failure(result, exception.reason ?: @"");
    } @catch (...) {
        Failure(result, @"");
    }
}

// AudioSession falls back to the default output when a UID is missing.
// Never reopen an explicit route on a different device without consent.
bool OutputAvailable(const Settings& settings) {
    if (settings.output_uid.empty()) return true;
    for (const auto& device : AudioSession::Outputs())
        if (device.id == settings.output_uid) return true;
    return false;
}

// The source object number is transient. Validate its owner as well before
// every start, including a restart after a long interruption.
bool SourceAvailable(const Settings& settings, int pid) {
    if (!settings.source_id || pid <= 0) return false;
    const auto suffix = " (" + std::to_string(pid) + ")";
    for (const auto& source : AudioSession::Sources())
        if (source.id == settings.source_id && source.name.ends_with(suffix)) return true;
    return false;
}

enum class Command { Start, Stop, Apply, Check };
}  // namespace

@implementation SukutAudio {
    dispatch_queue_t _queue;
    AudioSession _session;
    AdvancedMixAccess _access;
    Clock::time_point _restartAllowedAt;
    std::atomic<NSUInteger> _revision;
    std::atomic<NSUInteger> _endedRevision;
    BOOL _quitting;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("io.github.altarafiya.Sukut.audio", DISPATCH_QUEUE_SERIAL);
        _source = _output = @"";
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        _access.failures = (int)[prefs integerForKey:@"advancedFailures"];
        _access.locked_until = [prefs integerForKey:@"advancedLockedUntil"];
    }
    return self;
}

- (NSInteger)lockSeconds { return std::max<int64_t>(0, _access.locked_until - Now() + 999) / 1000; }
- (NSInteger)attemptsRemaining { return self.lockSeconds ? 0 : 3 - std::clamp(_access.failures, 0, 2); }

- (BOOL)unlock:(NSString *)code {
    auto result = _access.Attempt(code.UTF8String ?: "", Now());
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    [prefs setInteger:_access.failures forKey:@"advancedFailures"];
    [prefs setInteger:_access.locked_until forKey:@"advancedLockedUntil"];
    return result == AdvancedMixAccess::Result::Enabled;
}

- (Settings)snapshot {
    Settings s;
    s.engine = std::filesystem::path(NSBundle.mainBundle.resourcePath.fileSystemRepresentation) / "engine";
    s.mode = (int)_mode;
    s.buffering = (int)_buffering;
    s.cpu_saving = _buffering == 3 ? 0 : (int)_cpuSaving;
    s.amplification_db = (int)_amplification;
    s.background_db = (int)_background;
    s.mix = {_advanced == YES, (int)_voice, (int)_music, (int)_ambience};
    s.source_id = (uint32_t)_source.longLongValue;
    s.output_uid = _output.UTF8String ?: "";
    return s;
}

- (SKLevels *)levels {
    return [SukutAudio levelsForMode:_mode background:_background advanced:_advanced voice:_voice music:_music ambience:_ambience];
}

+ (SKLevels *)levelsForMode:(NSInteger)mode background:(NSInteger)background advanced:(BOOL)advanced
                      voice:(NSInteger)voice music:(NSInteger)music ambience:(NSInteger)ambience {
    const auto gains = cleanwave::ModeGains((int)mode, (int)background, {advanced == YES, (int)voice, (int)music, (int)ambience});
    SKLevels *levels = [SKLevels new];
    levels.voice = gains.voice_db;
    levels.music = gains.music_db;
    levels.background = gains.background_db;
    return levels;
}

- (void)perform:(Command)command reply:(SKAudioReply)reply {
    if (_quitting) return;
    if (command == Command::Start || command == Command::Stop) ++_revision;
    const NSUInteger revision = _revision;
    const auto settings = [self snapshot];
    const bool individual = _source.length > 0;
    const int pid = _sourcePID;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            SKAudioReport *result = [SKAudioReport new];
            Guard(result, [&] {
                if (command == Command::Stop || command == Command::Start) self->_session.Stop();
                if (command == Command::Stop) {
                    self->_restartAllowedAt = {};
                    return;
                }
                if (revision != self->_revision) return;
                if (command == Command::Apply) {
                    self->_session.SetMix(settings);
                    return;
                }
                if (command == Command::Start) {
                    if (individual && !SourceAvailable(settings, pid)) {
                        Failure(result, @"The selected audio app closed.");
                        return;
                    }
                    if (!OutputAvailable(settings)) {
                        Failure(result, @"Choose an available playback device.");
                        return;
                    }
                    if (revision != self->_revision) return;
                    self->_session.Start(settings);
                    // A permission dialog can block Start. Stop immediately on
                    // return, before any queued route listing or stale Apply.
                    if (revision != self->_revision) { self->_session.Stop(); return; }
                    if (individual && !SourceAvailable(settings, pid)) {
                        Failure(result, @"The selected audio app closed.");
                        return;
                    }
                }
                if (command == Command::Check && individual && !SourceAvailable(settings, pid)) {
                    Failure(result, @"The selected audio app closed.");
                    return;
                }
                auto health = self->_session.Check();
                // ResolveOutput can return the same numeric default even when
                // the selected UID is gone. Check the UID on every poll.
                if (!OutputAvailable(settings)) {
                    Failure(result, @"Choose an available playback device.");
                } else if (health.output_changed) {
                    self->_endedRevision = revision;
                    self->_session.Stop();
                    if (Clock::now() < self->_restartAllowedAt) {
                        Failure(result, @"The audio output keeps changing. Check the device and try again.");
                    } else {
                        // A slow Start must not use up the entire cooldown.
                        self->_restartAllowedAt = Clock::time_point::max();
                        result.state = SKAudioStateRestart;
                    }
                } else if (!health.active || !health.failure.empty()) {
                    Failure(result, Text(health.failure));
                } else {
                    if (self->_restartAllowedAt == Clock::time_point::max())
                        self->_restartAllowedAt = Clock::now() + std::chrono::seconds(8);
                    result.state = SKAudioStateActive;
                    result.heard = health.heard;
                    if (!health.warning.empty()) {
                        result.message = KnownMessage(Text(health.warning), @"Sukut received no audio. Check its system audio recording permission.");
                        result.recovery = SKRecoveryPermission;
                    }
                }
            });
            if (result.state == SKAudioStateFailed) {
                self->_endedRevision = revision;
                self->_session.Stop();
                self->_restartAllowedAt = {};
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                // A queued Apply can fail and stop playback before the main
                // thread gets to the preceding Start or Check reply.
                if (result.state == SKAudioStateActive && self->_endedRevision == revision) return;
                if (revision == self->_revision && !self->_quitting) reply(result);
            });
        }
    });
}

- (void)start:(SKAudioReply)reply { [self perform:Command::Start reply:reply]; }
- (void)stop:(SKAudioReply)reply { [self perform:Command::Stop reply:reply]; }
- (void)apply:(SKAudioReply)reply { [self perform:Command::Apply reply:reply]; }
- (void)check:(SKAudioReply)reply { [self perform:Command::Check reply:reply]; }

- (void)routes:(void (^)(NSArray<SKRoute *> *, NSArray<SKRoute *> *, NSString *))reply {
    if (_quitting) return;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            NSMutableArray *sources = [NSMutableArray array], *outputs = [NSMutableArray array];
            SKAudioReport *result = [SKAudioReport new];
            Guard(result, [&] {
                for (const auto &item : AudioSession::Outputs()) {
                    SKRoute *route = [SKRoute new];
                    route.name = Text(item.name);
                    route.key = Text(item.id);
                    if (route.key.length) [outputs addObject:route];
                }
                for (const auto &item : AudioSession::Sources()) {
                    SKRoute *route = [SKRoute new];
                    NSString *name = Text(item.name);
                    NSRange suffix = [name rangeOfString:@" (" options:NSBackwardsSearch];
                    if (suffix.location != NSNotFound) {
                        route.pid = [name substringFromIndex:suffix.location + 2].intValue;
                        name = [name substringToIndex:suffix.location];
                    }
                    route.name = [name hasPrefix:@"Process "] ? ErrorText(@"Audio process") : name;
                    route.key = @(item.id).stringValue;
                    [sources addObject:route];
                }
            });
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_quitting) reply(sources, outputs, result.message);
            });
        }
    });
}

- (void)shutdown:(void (^)(void))reply {
    _quitting = YES;
    ++_revision;
    __block BOOL replied = NO;
    void (^finish)(void) = ^{
        if (!replied) { replied = YES; reply(); }
    };
    // terminate: can enter a nested event loop while the main dispatch queue is
    // executing a Swift task. Deliver both replies via run-loop sources instead.
    CFRunLoopRef main = CFRunLoopGetMain();
    void (^deliver)(void) = ^{
        CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, finish);
        CFRunLoopWakeUp(main);
    };
    dispatch_async(_queue, ^{
        self->_session.Stop();
        deliver();
    });
    // macOS releases private taps on exit even if Start is still waiting for consent.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), deliver);
}
@end
