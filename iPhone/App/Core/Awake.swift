import UIKit

/// Keeps the screen on while copies are being made. Several places can ask for it at the same time.
@MainActor enum Awake {
    private static var asking = 0
    static func begin() { asking += 1; UIApplication.shared.isIdleTimerDisabled = true }
    static func end() { asking = max(0, asking - 1); if asking == 0 { UIApplication.shared.isIdleTimerDisabled = false } }
}
