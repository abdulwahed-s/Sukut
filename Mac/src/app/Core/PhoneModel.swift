import AppKit
import Observation

@MainActor @Observable final class PhoneModel {
    static let bundledCode = 104
    static let bundledVersion = "0.6.1"

    struct Confirmation {
        let serial: String
        let action: SKPhoneAction
    }

    private let bridge = SukutPhone()
    private(set) var devices: [SKPhoneDevice] = []
    private(set) var selected = ""
    private(set) var info: SKPhoneResult?
    private(set) var missingADB = false
    private(set) var checked = false
    private(set) var scanError = ""
    private(set) var refreshing = false
    private(set) var action: SKPhoneAction?
    private(set) var stage = 0
    private(set) var started = Date()
    private(set) var message = ""
    private(set) var lostConnection = false
    private(set) var retry: SKPhoneAction?
    private(set) var confirmation: Confirmation?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var quitting = false
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var scanning = false
    @ObservationIgnored private var waitingForPlay = false

    var device: SKPhoneDevice? { devices.first { $0.serial == selected } }
    var busy: Bool { action != nil }
    var installed: Bool { info?.installedCode != nil }
    var code: Int { info?.installedCode?.intValue ?? 0 }
    var ready: Bool { info?.ready == true && (!busy || action == .open || action == .playStore) }
    var canActivate: Bool { code >= 49 && !ready }
    var needsUpdate: Bool { installed && code < Self.bundledCode }
    var suggestedStep: Int {
        guard device != nil else { return 1 }
        guard info != nil else { return 2 }
        return code >= Self.bundledCode || ready ? 4 : 3
    }

    // PhoneTools owns all blocking calls and per-command deadlines on its serial queue.
    private func request(_ action: SKPhoneAction, _ item: SKPhoneDevice? = nil) async -> SKPhoneResult {
        await withCheckedContinuation { continuation in
            bridge.run(action, device: item) { continuation.resume(returning: $0) }
        }
    }

    func setVisible(_ value: Bool) {
        guard visible != value, !quitting else { return }
        visible = value
        revision += 1
        if !value {
            refreshing = false
            confirmation = nil
            info = nil
            checked = false
        } else {
            rescan()
        }
    }

    func shutdown() {
        setVisible(false)
        quitting = true
    }

    func select(_ serial: String) {
        guard !busy, confirmation == nil, serial != selected,
              devices.contains(where: { $0.serial == serial }) else { return }
        selected = serial
        info = nil
        clearMessage()
        rescan()
    }

    func rescan() {
        guard visible, !busy else { return }
        revision += 1
        refreshing = true
        if !scanning { Task { await scan() } }
    }

    func scan() async {
        guard visible, !busy, !scanning else { return }
        scanning = true
        let ticket = revision
        defer {
            scanning = false
            if revision == ticket { refreshing = false }
            else if refreshing && visible && !busy { Task { await scan() } }
        }
        let list = await request(.devices)
        guard revision == ticket, visible else { return }
        checked = true
        missingADB = list.missingADB
        let previous = device
        if !devices.elementsEqual(list.devices, by: {
            $0.serial == $1.serial && $0.state == $1.state && $0.model == $1.model
        }) {
            devices = list.devices
            for group in Dictionary(grouping: devices, by: \.model).values where group.count > 1 {
                for (index, row) in group.sorted(by: { $0.serial < $1.serial }).enumerated() {
                    row.label = L("Phone", "%@ · Phone %d", isolated(row.model), index + 1)
                }
            }
        }

        if device == nil || (previous?.state == "device" && device?.state == "device" && previous?.model != device?.model) {
            let lost = !selected.isEmpty
            // After losing a choice, even a single remaining phone needs a fresh selection.
            selected = devices.count == 1 && !lost && !lostConnection ? devices[0].serial : ""
            info = nil
            confirmation = nil
            if lost { disconnected() }
            else if !selected.isEmpty { clearMessage() }
        }
        guard let item = device, item.state == "device" else {
            scanError = list.error
            info = nil
            confirmation = nil
            return
        }
        let details = await request(.inspect, item)
        guard revision == ticket, visible else { return }
        scanError = details.error
        if !details.error.isEmpty {
            info = nil
            confirmation = nil
            return
        }
        if (retry == .activate && details.ready) || (retry == .deactivate && !details.ready) { clearMessage() }
        if waitingForPlay && details.installedCode != info?.installedCode { clearMessage() }
        if retry == .activate && (details.installedCode?.intValue ?? 0) < 49 { clearMessage() }
        if details.installedCode == nil && retry == .open { clearMessage() }
        if info?.installedCode != details.installedCode || info?.name != details.name { confirmation = nil }
        if info?.installedCode != details.installedCode || info?.ready != details.ready ||
            info?.version != details.version || info?.android != details.android || info?.name != details.name {
            info = details
        }
        if let pending = confirmation, (pending.action == .deactivate ? !ready : code >= Self.bundledCode) {
            confirmation = nil
        }
    }

    private func clearMessage() {
        retry = nil
        lostConnection = false
        message = ""
        waitingForPlay = false
    }

    private func disconnected() {
        clearMessage()
        lostConnection = true
        message = L("Phone", "Phone disconnected. Reconnect it and check the selected phone before trying again.")
    }

    func cancel() { confirmation = nil }

    func confirm() {
        guard let pending = confirmation, pending.serial == selected else { return }
        confirmation = nil
        perform(pending.action)
    }

    func run(_ action: SKPhoneAction) {
        guard !busy, confirmation == nil, info != nil else { return }
        switch action {
        case .deactivate where ready:
            confirmation = Confirmation(serial: selected, action: action)
        case .activate where canActivate, .open where installed, .playStore:
            perform(action)
        default: break // USB changes are reachable only through confirm().
        }
    }

    private func perform(_ operation: SKPhoneAction) {
        guard visible, !busy, let target = device else { return }
        revision += 1
        refreshing = false
        clearMessage()
        let expectedCode = code
        let expectedName = info?.name
        action = operation
        started = Date()
        stage = 0
        Task {
            defer {
                action = nil
                if visible { rescan() }
            }
            // Pin every stage to the originally selected transport. Never substitute a new phone.
            guard !quitting else { return }
            let check = await request(.inspect, target)
            guard !quitting else { return }
            guard check.error.isEmpty else { fail(check.error, operation); return }
            guard check.name == expectedName else { selected = ""; disconnected(); info = nil; return }
            let previous = check.installedCode?.intValue ?? 0
            let usb = operation == .install || operation == .update
            if previous != expectedCode || (usb && (previous >= Self.bundledCode || (previous > 0) != (operation == .update))) {
                fail(L("Phone", "The installed version changed. Check the phone and try again."), operation)
                return
            }
            stage = 1
            let result = await request(operation, target)
            guard !quitting else { return }
            guard result.error.isEmpty else { fail(result.error, operation); return }
            if operation == .playStore {
                if result.playOpened {
                    message = L("Phone", "Finish installing or updating Sukut in Google Play on your phone.")
                    waitingForPlay = true
                } else {
                    guard visible else { return }
                    let status = await request(.status, target)
                    guard !quitting else { return }
                    guard status.error.isEmpty else { fail(status.error, operation); return }
                    guard status.bundledCode == Self.bundledCode, status.bundledVersion == Self.bundledVersion else {
                        fail(L("Errors", "Sukut APK version information is missing or invalid. Reinstall Sukut."), operation)
                        return
                    }
                    if (status.installedCode?.intValue ?? 0) >= Self.bundledCode {
                        message = L("Phone", "Google Play is unavailable. The installed version is already as new as the USB copy or newer.")
                    } else if visible {
                        confirmation = Confirmation(serial: target.serial, action: status.installedCode == nil ? .install : .update)
                    }
                }
                return
            }
            // A hidden page makes no follow-up probes. Reopening always inspects afresh.
            guard visible else { return }
            stage = 2
            let final = await request(.inspect, target)
            guard !quitting else { return }
            guard final.error.isEmpty else { fail(final.error, operation); return }
            if visible { info = final }
            switch operation {
            case .activate:
                if !final.ready {
                    fail(L("Errors", "Sukut worker is no longer ready. Keep the phone unlocked and activate again."), operation)
                } else if result.shortcutUnavailable {
                    message = L("Phone", "The phone didn’t allow the Developer options shortcut. You can still use Sukut.")
                }
            case .deactivate:
                if final.ready { fail(L("Errors", "Could not deactivate Sukut."), operation) }
            case .open: message = L("Phone", "Sukut opened on the phone.")
            case .install, .update:
                if final.installedCode?.intValue != Self.bundledCode {
                    fail(L("Errors", "Sukut APK installation did not report the expected version. Check the phone and retry."), operation)
                } else { message = result.message }
            default: break
            }
        }
    }

    private func fail(_ reason: String, _ operation: SKPhoneAction) {
        message = reason
        // Retry never reuses an old installation or deactivation confirmation.
        retry = operation == .install || operation == .update ? .playStore : operation
        info = nil
    }

    func chooseADB() {
        let panel = NSOpenPanel()
        panel.message = L("Phone", "Choose the adb executable from Google’s Android SDK Platform-Tools.")
        panel.begin { [weak self] answer in
            guard let self, answer == .OK, let url = panel.url, !self.busy else { return }
            guard url.lastPathComponent == "adb", url.isFileURL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  FileManager.default.isExecutableFile(atPath: url.path) else {
                self.message = L("Phone", "Choose an executable adb file.")
                return
            }
            UserDefaults.standard.set(url.path, forKey: "adbPath")
            self.cancel()
            self.clearMessage()
            self.rescan()
        }
    }
}
