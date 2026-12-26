#if SUKUT_PREVIEW
import AppKit

extension VideoModel {
    func startPreview() -> Bool {
        let d = UserDefaults.standard
        if let path = d.string(forKey: "videoTest"), let audio {
            Task {
                await VideoFlowTest(model: self, audio: audio, folder: URL(fileURLWithPath: path)).run()
                NSApp.terminate(nil)
            }
            return true
        }
        guard let kind = d.string(forKey: "videoPreview") else { return false }
        Task { @MainActor in
            // Keep the other windows below the player.
            NSApp.windows.forEach { $0.level = NSWindow.Level(rawValue: -1) }
            if let path = d.string(forKey: "openVideo") {
                open(URL(fileURLWithPath: path))
                while opening { try? await Task.sleep(for: .milliseconds(20)) }
                simulate(kind)
            } else { show() }
        }
        return true
    }
}
#endif
