#import "SukutPhone.h"
#import "Errors.h"
#include "window/PhoneTools.h"
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

using namespace sukut::bridge;
using sukut::window::PhoneTools;
using sukut::window::PhoneDevice;

@implementation SKPhoneDevice
@end
@implementation SKPhoneResult
- (instancetype)init {
    if ((self = [super init])) {
        _devices = @[];
        _message = _error = _name = _android = _version = _bundledVersion = @"";
    }
    return self;
}
@end

namespace {
NSString *AdbPath() {
#if SUKUT_PREVIEW
    // A fixture must never fall through to a real SDK, even if the fake is missing.
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"phoneTest"] ||
        [NSUserDefaults.standardUserDefaults stringForKey:@"phonePreview"]) {
        const char *path = std::getenv("SUKUT_ADB");
        if (!path || ![[@(path) lastPathComponent] isEqual:@"fake-adb"] ||
            [[NSUserDefaults.standardUserDefaults stringForKey:@"phonePreview"] isEqual:@"noadb"]) return nil;
        return @(path);
    }
#endif
    NSString *development = [NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent
                             stringByAppendingPathComponent:@"../../toolchain/platform-tools/adb"];
    NSArray *candidates = @[
        [NSUserDefaults.standardUserDefaults stringForKey:@"adbPath"] ?: @"",
        NSProcessInfo.processInfo.environment[@"SUKUT_ADB"] ?: @"",
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Android/sdk/platform-tools/adb"],
        development.stringByStandardizingPath, @"/opt/homebrew/bin/adb", @"/usr/local/bin/adb"
    ];
    for (NSString *path in candidates) {
        if (path.isAbsolutePath && [NSFileManager.defaultManager isExecutableFileAtPath:path]) return path;
    }
    return nil;
}

NSString *PhoneMessage(const std::string &text) {
    if (text.find("INSTALL_FAILED_USER_RESTRICTED") != std::string::npos)
        return ErrorText(@"Approve installation on the phone. On Xiaomi, enable Install via USB in Developer options.");
    if (text.find("User is locked") != std::string::npos || text.find("user is locked") != std::string::npos)
        return ErrorText(@"Unlock the phone to continue.");
    return KnownMessage(Text(text), @"Sukut couldn’t complete the phone action. Unlock the phone and check the USB connection.");
}

// After a restart Android keeps apps closed until the first unlock. Sukut's
// worker then only looks inactive, so ask Android before saying that.
bool LockedSinceRestart(NSString *adb, NSString *serial) {
    const auto deadline = dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC);
    const auto ask = [&](NSArray<NSString *> *arguments) -> NSString * {
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:adb];
        task.arguments = [@[@"-s", serial, @"shell", @"am"] arrayByAddingObjectsFromArray:arguments];
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        dispatch_semaphore_t ended = dispatch_semaphore_create(0);
        task.terminationHandler = ^(NSTask *) { dispatch_semaphore_signal(ended); };
        if (![task launchAndReturnError:nil]) throw sukut::window::PhoneError("Could not start ADB. Install the adb package.");
        if (dispatch_semaphore_wait(ended, deadline)) {
            // A hung client can ignore SIGTERM. NSTask reaps the child.
            if (task.running) kill(task.processIdentifier, SIGKILL);
            throw sukut::window::PhoneError("timeout");
        }
        if (task.terminationStatus != 0) return nil;
        // A descendant can still hold the writer. Never wait for EOF.
        int fd = pipe.fileHandleForReading.fileDescriptor;
        char bytes[4096];
        auto count = fcntl(fd, F_SETFL, O_NONBLOCK) == 0 ? read(fd, bytes, sizeof(bytes)) : -1;
        NSString *answer = count > 0 ? [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding] : nil;
        return [answer stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    };
    const auto currentUser = [&] {
        NSString *answer = ask(@[@"get-current-user"]);
        if (!answer.length) throw sukut::window::PhoneError("Unlock the phone, allow USB debugging, then refresh devices.");
        return PhoneTools::ParseUser(answer.UTF8String);
    };
    int user = currentUser();
    NSString *state = ask(@[@"get-started-user-state", @(user).stringValue]);
    // Old Android may lack this optional command. Verify the phone is still there.
    if (!state.length && currentUser() != user) throw sukut::window::PhoneError("Could not identify the current Android user.");
    return [state isEqual:@"RUNNING_LOCKED"];
}

void Run(SKPhoneAction action, SKPhoneDevice *item, SKPhoneResult *result) {
    NSString *adb = AdbPath();
    if (!adb) {
        result.missingADB = YES;
        result.error = ErrorText(@"Install Android SDK Platform-Tools, then choose the adb executable.");
        return;
    }
    auto bundle = std::filesystem::path(NSBundle.mainBundle.resourcePath.fileSystemRepresentation) / "android";
    PhoneTools phone(bundle, adb.fileSystemRepresentation);
    if (action == SKPhoneActionDevices) {
        NSMutableArray *list = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (const auto &device : phone.Devices()) {
            SKPhoneDevice *row = [SKPhoneDevice new];
            row.serial = Text(device.serial);
            if ([seen containsObject:row.serial]) {
                result.error = ErrorText(@"Sukut can’t distinguish these phones. Connect one phone at a time.");
                return;
            }
            [seen addObject:row.serial];
            row.model = Text(device.model);
            row.state = Text(device.state);
            // PhoneDevice::Label appends part (sometimes all) of the serial.
            row.label = row.model;
            row.notReady = device.state == "device" ? @"" : PhoneMessage(PhoneTools::NotReady(device));
            [list addObject:row];
        }
        result.devices = list;
        return;
    }
    if (!item) {
        result.error = ErrorText(@"Select a connected phone first.");
        return;
    }
    if (item.notReady.length) { result.error = item.notReady; return; }
    PhoneDevice device{item.serial.UTF8String, item.state.UTF8String, item.model.UTF8String};
    switch (action) {
        case SKPhoneActionDevices: break;
        case SKPhoneActionInspect: {
            const auto info = phone.Inspect(device);
            if (info.sukut_code && !info.worker_ready && LockedSinceRestart(adb, item.serial)) {
                result.error = ErrorText(@"Unlock the phone to continue.");
                return;
            }
            result.name = Text(info.name);
            result.android = Text(info.android);
            result.version = Text(info.sukut_version);
            if (info.sukut_code) result.installedCode = @(*info.sukut_code);
            result.ready = info.worker_ready;
            break;
        }
        case SKPhoneActionStatus: {
            const auto status = phone.Status(device);
            if (status.installed_code) result.installedCode = @(*status.installed_code);
            result.bundledVersion = Text(status.bundled_version);
            result.bundledCode = status.bundled_code;
            break;
        }
        case SKPhoneActionPlayStore:
            try {
                result.playOpened = phone.OpenPlayStore(device);
            } catch (const sukut::window::PhoneError &error) {
                // Play can be installed but disabled for this Android user.
                // Only a missing handler enters the normal USB confirmation flow.
                if (![Text(error.what()) localizedCaseInsensitiveContainsString:@"unable to resolve intent"]) throw;
                result.playOpened = NO;
            }
            break;
        case SKPhoneActionInstall:
        case SKPhoneActionUpdate: result.message = PhoneMessage(phone.Install(device, action == SKPhoneActionUpdate)); break;
        case SKPhoneActionOpen: result.message = PhoneMessage(phone.Open(device)); break;
        case SKPhoneActionActivate: {
            // PhoneTools checks user, version and the worker before activation.
            const auto message = phone.Activate(device);
            result.shortcutUnavailable = message.find("shortcut setup was not allowed") != std::string::npos;
            break;
        }
        case SKPhoneActionDeactivate: result.message = PhoneMessage(phone.Deactivate(device)); break;
    }
}
}  // namespace

@implementation SukutPhone {
    dispatch_queue_t _queue;
}
- (instancetype)init {
    if ((self = [super init])) _queue = dispatch_queue_create("io.github.altarafiya.Sukut.phone", DISPATCH_QUEUE_SERIAL);
    return self;
}

- (void)run:(SKPhoneAction)action device:(SKPhoneDevice *)device reply:(void (^)(SKPhoneResult *))reply {
    dispatch_async(_queue, ^{
        @autoreleasepool {
            SKPhoneResult *result = [SKPhoneResult new];
            @try {
                try { Run(action, device, result); }
                catch (const std::exception &e) { result.error = PhoneMessage(e.what()); }
            } @catch (...) {
                result.error = PhoneMessage("");
            }
            dispatch_async(dispatch_get_main_queue(), ^{ reply(result); });
        }
    });
}
@end
