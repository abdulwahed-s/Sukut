// Link the real bridge against a deterministic session double. No capture, permissions or playback.
#import "bridge/SukutAudio.h"
#include "AudioSession.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <stdexcept>
#include <thread>

using namespace std::chrono_literals;
namespace {
enum class Fault { None, Permission, Exception, Missing, OutputChanged, Disconnect, MissingUID, WaitForConsent, Stall };
std::atomic<Fault> fault{Fault::None};
std::atomic<bool> active{}, entered{}, disconnected{};
std::atomic<bool> replaced{}, applied{};
std::atomic<int> starts{};
void Require(bool ok, const char *reason) {
    if (!ok) { std::fprintf(stderr, "%s\n", reason); std::exit(1); }
}
void Wait(BOOL (^done)(void), double timeout = 2) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!done() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    Require(done(), "Bridge timed out");
}
}

namespace sukut::mac {
struct AudioSession::State {};
AudioSession::AudioSession() = default;
AudioSession::~AudioSession() = default;
void AudioSession::Stop() noexcept { active = false; }
void AudioSession::Start(const Settings &) {
    Require(!NSThread.isMainThread, "Session ran on main thread");
    starts++;
    entered = true;
    if (fault == Fault::Permission)
        throw std::runtime_error("Could not start system audio capture. Check Sukut’s permission in System Settings (-54).");
    if (fault == Fault::Stall) std::this_thread::sleep_for(3550ms);
    if (fault == Fault::Disconnect) disconnected = true;
    while (fault == Fault::WaitForConsent) std::this_thread::sleep_for(1ms);
    active = true;
}
void AudioSession::SetMix(const Settings &) {
    applied = true;
    if (fault == Fault::Exception) @throw [NSException exceptionWithName:@"Test" reason:nil userInfo:nil];
}
Health AudioSession::Check() const {
    if (fault == Fault::Missing) return {false, false, "The selected audio app closed."};
    if (disconnected || fault == Fault::OutputChanged) return {false, true};
    return {active.load()};
}
std::vector<Device> AudioSession::Outputs() {
    if (disconnected || fault == Fault::MissingUID) return {};
    return {{"chosen", "Fixture"}};
}
std::vector<Source> AudioSession::Sources() { return {{42, replaced ? "Fixture (101)" : "Fixture (100)"}}; }
}

int main() {
    @autoreleasepool {
        SukutAudio *audio = [SukutAudio new];
        audio.mode = 2;
        audio.advanced = YES;
        audio.music = -21;
        audio.voice = -20;
        Require(audio.levels.music == -100 && audio.levels.voice == -20, "Bad mute detent");
        __block SKAudioReport *report = nil;
        SKAudioReply receive = ^(SKAudioReport *r) {
            Require(NSThread.isMainThread, "Reply off main thread");
            report = r;
        };
        SKAudioReport *(^expect)(SKAudioState) = ^SKAudioReport *(SKAudioState state) {
            Wait(^BOOL{ return report != nil; });
            Require(report.state == state, "Unexpected state");
            auto last = report;
            report = nil;
            return last;
        };
        [audio apply:receive];
        expect(SKAudioStateStopped);
        Require(starts == 0, "Changing mode started a session");
        fault = Fault::Permission;
        [audio start:receive];
        auto failure = expect(SKAudioStateFailed);
        Require(failure.recovery == SKRecoveryPermission && [failure.message containsString:@"-54"], "Permission or OSStatus lost");
        // Hold the main loop until a later Apply has already stopped the
        // session. The earlier successful Start must no longer turn on the UI.
        fault = Fault::Exception;
        applied = false;
        [audio start:^(SKAudioReport *) { Require(false, "Active reply after failed Apply"); }];
        [audio apply:receive];
        for (int i = 0; i < 1000 && (!applied || active); ++i) std::this_thread::sleep_for(1ms);
        Require(applied && !active, "Apply did not stop startup");
        expect(SKAudioStateFailed);
        fault = Fault::None;
        [audio start:receive];
        expect(SKAudioStateActive);
        fault = Fault::Exception;
        [audio apply:receive];
        expect(SKAudioStateFailed);
        Require(!active, "NSException left capture running");
        fault = Fault::None;
        [audio start:receive];
        expect(SKAudioStateActive);
        fault = Fault::Missing;
        [audio check:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoverySource && !active, "Source recovery");
        fault = Fault::OutputChanged;
        [audio start:receive];
        expect(SKAudioStateRestart);
        [audio start:receive];
        expect(SKAudioStateFailed);
        Require(!active, "Restart loop");
        fault = Fault::None;
        [audio start:^(SKAudioReport *) { Require(false, "Stale start accepted"); }];
        [audio stop:receive];
        expect(SKAudioStateStopped);
        Require(!active, "Stop left capture running");
        // A blocked Start must not publish an active state or allow a
        // superseded queued restart to open another tap.
        entered = false;
        fault = Fault::WaitForConsent;
        const int beforeConsent = starts;
        [audio start:^(SKAudioReport *) { Require(false, "Late consent published"); }];
        Wait(^BOOL{ return entered.load(); });
        [audio start:^(SKAudioReport *) { Require(false, "Queued restart accepted"); }];
        [audio stop:receive];
        fault = Fault::None;
        expect(SKAudioStateStopped);
        Require(!active && starts == beforeConsent + 1, "Stop did not cancel startup");

        audio.source = @"42";
        audio.sourcePID = 101;
        const int beforeSelection = starts;
        [audio start:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoverySource && starts == beforeSelection,
                "Reused source object captured a different app");
        audio.source = @"invalid";
        [audio start:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoverySource && starts == beforeSelection,
                "Invalid source expanded to all audio");
        audio.source = @"42";
        audio.sourcePID = 100;
        entered = false;
        fault = Fault::WaitForConsent;
        [audio start:receive];
        Wait(^BOOL{ return entered.load(); });
        replaced = true;
        fault = Fault::None;
        Require(expect(SKAudioStateFailed).recovery == SKRecoverySource && !active,
                "Reused source object during permission wait");
        replaced = false;
        [audio start:receive];
        expect(SKAudioStateActive);
        replaced = true;
        [audio check:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoverySource && !active,
                "Reused source object during filtering");
        replaced = false;
        const int beforeOutput = starts;
        audio.output = @"chosen";
        disconnected = true;
        [audio start:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoveryOutput && starts == beforeOutput,
                "Missing output fell back to default");
        disconnected = false;
        fault = Fault::Disconnect;
        [audio start:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoveryOutput && !active,
                "Output lost during start");
        disconnected = false;
        fault = Fault::None;
        [audio start:receive];
        expect(SKAudioStateActive);
        disconnected = true;
        [audio check:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoveryOutput && !active,
                "Disconnected output restarted on default");
        disconnected = false;
        [audio start:receive];
        expect(SKAudioStateActive);
        // A missing UID need not change the resolved device ID in Check().
        fault = Fault::MissingUID;
        [audio check:receive];
        Require(expect(SKAudioStateFailed).recovery == SKRecoveryOutput && !active,
                "Missing UID hidden by unchanged default device ID");
        fault = Fault::None;
        [audio start:receive];
        expect(SKAudioStateActive);
        __block int replies = 0;
        [audio shutdown:^{ ++replies; }];
        Wait(^BOOL{ return replies == 1; });

        Require(!active, "Quit left returned output running");

        SukutAudio *blocked = [SukutAudio new];
        fault = Fault::Stall;
        entered = false;
        [blocked start:^(SKAudioReport *) { Require(false, "Start accepted during Quit"); }];
        Wait(^BOOL{ return entered.load(); });
        NSDate *before = NSDate.date;
        [blocked shutdown:^{ ++replies; }];
        Wait(^BOOL{ return replies == 2; }, 3.45);
        Require(-before.timeIntervalSinceNow >= 2.9, "Quit fallback fired too soon");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
        Require(!active && replies == 2, "Shutdown failed to release session or replied twice");
    }
    return 0;
}
