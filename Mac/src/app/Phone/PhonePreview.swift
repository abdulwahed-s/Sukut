#if SUKUT_PREVIEW
import AppKit

@MainActor enum PhonePreview {
    static var enabled: Bool {
        UserDefaults.standard.string(forKey: "phonePreview") != nil || UserDefaults.standard.bool(forKey: "phoneTest")
    }

    // A window in the background may be covered. Run one scan only.
    static func start(_ phone: PhoneModel, window: NSWindow?, step: (Int) -> Void, help: () -> Void) async -> Bool {
        guard enabled else { return false }
        let defaults = UserDefaults.standard
        let page = defaults.string(forKey: "phonePreview") ?? ""
        // Keep this window below the others until PhoneTools finishes its
        // offline transport retries.
        let level = window?.level
        if !page.isEmpty { window?.level = NSWindow.Level(rawValue: -1) }
        defer { if let level { window?.level = level } }
        phone.setVisible(true)
        while phone.refreshing && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        if defaults.bool(forKey: "phoneTest"), let dir = getenv("SUKUT_FAKE_DIR"),
           let adb = getenv("SUKUT_ADB"), String(cString: adb) == String(cString: dir) + "/fake-adb" {
            await PhoneFlowTest(phone: phone, folder: URL(fileURLWithPath: String(cString: dir))).run()
            NSApp.terminate(nil)
        }
        if page == "help" { help() }
        if let number = Int(page) { step(number) }
        if page == "activate" { step(4); phone.run(.activate) }
        if page == "install" { step(3); phone.run(.playStore) }
        if page == "disconnect" {
            step(4)
            phone.run(.activate)
            while (phone.busy || phone.refreshing) && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        if page == "deactivate" { phone.run(.deactivate) }
        return true
    }
}
#endif
