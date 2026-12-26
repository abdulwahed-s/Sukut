#if SUKUT_PREVIEW
import Foundation

// Mac/tests/fake-adb --test exercises the app model, serial bridge, PhoneTools and bundled files.
// No UI automation, permission clicks, audio session or real Android transport.
@MainActor struct PhoneFlowTest {
    let phone: PhoneModel
    let folder: URL

    struct Failure: Error { let line: Int }

    func run() async {
        let result: String
        do {
            try await exercise()
            result = "PASS Phone flows"
        } catch let failure as Failure {
            result = "FAIL PhoneFlowTest.swift line \(failure.line)"
        } catch {
            result = "FAIL fixture I/O"
        }
        try? (result + "\n").write(to: folder.appendingPathComponent("result"), atomically: true, encoding: .utf8)
    }

    private func check(_ condition: Bool, line: Int = #line) throws {
        if !condition { throw Failure(line: line) }
    }

    private func wait() async throws {
        let deadline = Date().addingTimeInterval(40)
        while phone.busy || phone.refreshing {
            try check(Date() < deadline)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func state(_ name: String) throws {
        try name.write(to: folder.appendingPathComponent("state"), atomically: true, encoding: .utf8)
    }

    private func scan(_ name: String) async throws {
        try state(name)
        await phone.scan()
    }

    private func events() throws -> [String] {
        try String(contentsOf: folder.appendingPathComponent("events"), encoding: .utf8).components(separatedBy: "\n")
    }

    private func exercise() async throws {
        try check(phone.checked && phone.devices.isEmpty && !phone.missingADB)
        phone.setVisible(false)
        let before = try events()
        phone.rescan()
        await phone.scan()
        try check(try events() == before)
        try state("unauthorized")
        phone.setVisible(true)
        try await wait()
        try check(phone.device?.state == "unauthorized" && phone.suggestedStep == 2)
        try await scan("offline")
        try check(phone.device?.state == "offline" && phone.info == nil)
        try await scan("restarted")
        try check(phone.scanError == L("Errors", "Unlock the phone to continue.") && phone.info == nil)
        for scenario in ["locked", "baduser", "broken"] {
            try await scan(scenario)
            try check(!phone.scanError.isEmpty && phone.info == nil)
        }
        try await scan("duplicate")
        try check(phone.devices.isEmpty && !phone.scanError.isEmpty)
        try await scan("twins")
        try check(Set(phone.devices.map(\.label)).count == 2)
        try await scan("multiple")
        try check(phone.devices.count == 2 && phone.selected.isEmpty)
        try check(phone.devices.allSatisfy { !$0.label.contains($0.serial.suffix(4)) })
        phone.select(phone.devices[1].serial)
        try await wait()
        try check(phone.ready)
        phone.select(phone.devices[0].serial)
        try await wait()
        try check(!phone.ready && phone.suggestedStep == 4)
        try await scan("missing")
        try check(!phone.installed && phone.suggestedStep == 3)
        phone.run(.playStore)
        try await wait()
        try check(try events().contains("play") && phone.confirmation == nil)
        try await scan("playerror")
        phone.run(.playStore)
        try await wait()
        try check(phone.confirmation == nil && phone.message == L("Errors", "Unlock the phone to continue."))
        try await scan("playdisabled")
        phone.run(.playStore)
        try await wait()
        try check(phone.confirmation?.action == .install && !(try events()).contains("install"))
        phone.cancel()
        try await scan("obsolete")
        try check(phone.needsUpdate && !phone.canActivate)
        try await scan("old")
        try check(phone.canActivate && phone.needsUpdate)
        for scenario in ["current", "newer"] {
            try await scan(scenario)
            try check(phone.code >= 104 && !phone.needsUpdate && phone.suggestedStep == 4)
            phone.run(.playStore)
            try await wait()
            try check(phone.confirmation == nil && phone.retry == nil)
        }
        try await scan("usb")
        phone.run(.playStore)
        try await wait()
        try check(phone.confirmation?.action == .install)
        phone.cancel()
        phone.run(.install)
        try check(!phone.busy && phone.confirmation == nil)
        phone.run(.playStore)
        try await wait()
        try await scan("replacement")
        try check(phone.confirmation == nil && phone.selected.isEmpty)
        phone.confirm()
        phone.run(.activate)
        try check(!phone.busy)
        try await scan("usb")
        phone.select(phone.devices[0].serial)
        try await wait()
        phone.run(.playStore)
        try await wait()
        try check(phone.confirmation?.action == .install)
        try await scan("changed")
        try check(phone.confirmation == nil && phone.selected.isEmpty)
        phone.confirm()
        try check(try !events().contains("install"))
        for scenario in ["signature", "abi", "restricted", "usb", "upgrade"] {
            try await scan(scenario)
            if scenario == "signature" { phone.select(phone.devices[0].serial); try await wait() }
            phone.run(.playStore)
            try await wait()
            if scenario == "upgrade" {
                try check(phone.code == 103 && phone.needsUpdate && phone.suggestedStep == 3)
                try check(phone.confirmation?.action == .update)
            } else { try check(phone.confirmation != nil) }
            phone.confirm()
            try await wait()
            switch scenario {
            case "abi": try check(phone.message == L("Errors", "This phone needs a compatible arm64 build."))
            case "signature": try check(phone.message == L("Errors", "The signatures differ. Update Sukut from its original store."))
            case "restricted": try check(phone.message == L("Errors", "Approve installation on the phone. On Xiaomi, enable Install via USB in Developer options."))
            default: try check(phone.retry == nil && phone.code == 104 && !phone.needsUpdate)
            }
        }
        try await scan("stale")
        try check(!phone.ready)
        try await scan("failure")
        phone.run(.activate)
        try await wait()
        try check(phone.retry == .activate && !phone.ready)
        try await scan("obsolete")
        try check(phone.retry == nil && !phone.canActivate)
        try await scan("connected")
        phone.run(.activate)
        try await wait()
        try check(phone.ready && phone.retry == nil)
        try check(try events().contains("shortcut"))
        phone.run(.open)
        try await wait()
        try check(phone.ready && phone.retry == nil)
        phone.run(.deactivate)
        try check(phone.confirmation?.action == .deactivate)
        phone.cancel()
        try check(try !events().contains("stop"))
        phone.run(.deactivate)
        phone.confirm()
        try await wait()
        try check(!phone.ready && phone.retry == nil)
        try await scan("refused")
        phone.run(.activate)
        try await wait()
        try check(phone.ready && phone.message == L("Phone", "The phone didn’t allow the Developer options shortcut. You can still use Sukut."))
        try await scan("disconnect")
        phone.run(.activate)
        try await wait()
        try check(phone.device == nil && phone.message == L("Phone", "Phone disconnected. Reconnect it and check the selected phone before trying again."))
        for scenario in ["stalled", "timeout"] {
            try await scan(scenario)
            if scenario == "stalled" { phone.select(phone.devices[0].serial); try await wait() }
            phone.run(.activate)
            try await wait()
            try check(!phone.ready && phone.retry == .activate)
            let expected = scenario == "timeout"
                ? L("Errors", "The phone did not respond in time. Unlock it and try again.")
                : L("Errors", "Sukut worker did not connect. Keep the phone unlocked and open Sukut, then retry.")
            try check(phone.message == expected)
        }
        try await scan("connected")
        let prior = try events()
        phone.run(.activate)
        try check(phone.busy)
        phone.shutdown()
        try await wait()
        try check(try events() == prior && !prior.contains("unexpected"))
    }
}
#endif
