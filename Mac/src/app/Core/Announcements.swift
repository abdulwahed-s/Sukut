import AppKit

// Post once from the model. The window, setup and menu can all be visible.
@MainActor func announce(_ text: String) {
    #if SUKUT_PREVIEW
    if VideoModel.previewing { return }
    #endif
    NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                         userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
}
