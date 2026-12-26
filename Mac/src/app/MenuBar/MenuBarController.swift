import SwiftUI

@MainActor final class MenuBarController: NSObject, NSPopoverDelegate {
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    let audio: AudioModel
    let video: VideoModel
    let navigation: Navigation
    private let preferences: Preferences

    init(audio: AudioModel, video: VideoModel, navigation: Navigation, preferences: Preferences) {
        self.audio = audio
        self.video = video
        self.navigation = navigation
        self.preferences = preferences
        super.init()
    }

    func install() {
        popover.behavior = .transient
        popover.delegate = self
        if let button = item.button {
            button.target = self
            button.action = #selector(pressed)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel(L("Core", "Sukut"))
        }
        observeState()
        NotificationCenter.default.addObserver(self, selector: #selector(menuOpened(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    @objc private func menuOpened(_ event: Notification) {
        guard let menu = event.object as? NSMenu, menu.supermenu === NSApp.mainMenu,
              menu.title == Page.audio.title, !audio.phase.busy else { return }
        audio.refresh()
    }

    private func observeState() {
        withObservationTracking {
            let phase = audio.phase
            item.button?.image = StatusMark.image(on: phase == .on || phase == .standby && audio.confirmed)
            item.button?.toolTip = L("MenuBar", "Sukut · %@", phase.title)
            item.button?.setAccessibilityValue(phase.title)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeState() }
        }
    }

    @objc private func pressed(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let context = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if popover.isShown {
            popover.close()
            if !context { return }
        }
        if context {
            audio.refreshThenShowMenu { [weak self, weak button] in
                guard let self, let button, !popover.isShown else { return }
                button.highlight(true)
                defer { button.highlight(false) }
                commands().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
            }
            return
        }
        audio.refresh()
        let height = (button.window?.screen?.visibleFrame.height ?? 600) - 32
        let view = MenuPanel(controller: self, availableHeight: height)
            #if SUKUT_PREVIEW
            .previewTextSize()
            #endif
            .buttonStyle(KeyButtonStyle(.automatic))
            .environment(audio).environment(preferences)
            .environment(\.layoutDirection, isArabic ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: isArabic ? "ar" : "en"))
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        popover.animates = preferences.animations && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func resize(to size: CGSize) {
        guard popover.isShown, size.height > 0 else { return }
        let target = NSSize(width: size.width, height: ceil(size.height))
        if popover.contentSize != target { popover.contentSize = target }
    }

    func dismiss() { popover.performClose(nil) }
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    func openWindow() { dismiss(); navigation.show() }
    func openVideo() { dismiss(); NSApp.activate(); video.choose() }
    func openPrivacy() { dismiss(); AudioPrivacy.openSettings() }
    func openPerformance() {
        dismiss()
        navigation.show(.audio)
        navigation.performance = true
    }
    func quit() { dismiss(); NSApp.terminate(nil) }

    func commands(dock: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ name: String, to parent: NSMenu, checked: Bool = false, enabled: Bool = true,
                 action: @escaping () -> Void) {
            let entry = ActionItem(title: name, action: #selector(ActionItem.invoke), keyEquivalent: "")
            entry.target = entry
            entry.handler = action
            entry.state = checked ? .on : .off
            entry.isEnabled = enabled
            parent.addItem(entry)
        }
        add(audio.powerTitle, to: menu, enabled: audio.phase != .stopping, action: audio.canStop ? audio.stop : audio.start)
        if !dock, !audio.message.isEmpty {
            add(audio.phase.title, to: menu, enabled: false) {}
            if audio.recovery == .permission {
                add(L("Audio", "Open System Settings"), to: menu, action: openPrivacy)
            }
        }
        menu.addItem(.separator())
        for mode in AudioMode.allCases {
            add(mode.title, to: menu, checked: audio.mode == mode) { [audio] in audio.select(mode) }
        }
        menu.addItem(.separator())
        if !dock {
            func submenu(_ title: String, _ choices: [QuickChoice]) {
                let sub = QuickChoice.menu(choices, title: title)
                let entry = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                entry.submenu = sub
                entry.isEnabled = !audio.phase.busy
            }
            if audio.mode == .customMix {
                func levels(_ title: String, _ key: ReferenceWritableKeyPath<AudioModel, Int>, minimum: Int) {
                    submenu(title, (minimum...10).reversed().map { level in
                        let label = levelText(level)
                        return QuickChoice(title: label, selected: audio[keyPath: key] == level) { [audio] in
                            audio[keyPath: key] = level
                        }
                    })
                }
                if audio.advanced {
                    levels(L("Audio", "Voice"), \.voice, minimum: -21)
                    levels(L("Audio", "Music"), \.music, minimum: -21)
                    levels(L("Audio", "Background"), \.ambience, minimum: -21)
                } else { levels(L("Audio", "Background Level"), \.background, minimum: -20) }
            }
            for kind in [RouteKind.source, .output] { submenu(kind.title, audio.routeChoices(kind)) }
            submenu(L("Audio", "Engine Performance"), performanceChoices)
            menu.addItem(.separator())
            add(L("MenuBar", "Open Sukut"), to: menu, action: openWindow)
        }
        add(L("Video", "Open Video…"), to: menu, enabled: !video.saving, action: openVideo)
        if !dock {
            menu.addItem(.separator())
            add(L("MenuBar", "Quit Sukut"), to: menu, action: quit)
        }
        return menu
    }

    var performanceChoices: [QuickChoice] {
        let current = audio.performance
        var choices = [QuickChoice(title: L("Audio", "Smart Mode"), selected: current.smart) { [audio] in
            var next = audio.performance
            next.smart = true
            audio.apply(next)
        }]
        for profile in Profile.allCases {
            choices.append(QuickChoice(title: profile.title, selected: !current.smart && current.profile == profile) { [audio] in
                audio.apply(Performance(smart: false, profile: profile, cpu: audio.performance.cpu))
            })
        }
        let available = !navigation.setup && !navigation.upgrade && !navigation.performance &&
            !navigation.audioHelp && !audio.asksForCode
        choices.append(QuickChoice(title: L("MenuBar", "More Settings…"), enabled: available, action: openPerformance))
        return choices
    }
}

private final class ActionItem: NSMenuItem {
    var handler: (() -> Void)?
    @objc func invoke() { handler?() }
}

struct QuickChoice {
    let title: String
    var selected: Bool?
    var enabled = true
    let action: () -> Void

    @MainActor static func menu(_ choices: [QuickChoice], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for choice in choices {
            if choice.selected == nil { menu.addItem(.separator()) }
            let entry = ActionItem(title: choice.title, action: #selector(ActionItem.invoke), keyEquivalent: "")
            entry.target = entry
            entry.handler = choice.action
            entry.state = choice.selected == true ? .on : .off
            entry.isEnabled = choice.enabled
            menu.addItem(entry)
        }
        return menu
    }

    // Keep the native tracking menu and its cancellation semantics when
    // invoking a borderless menu from the keyboard.
    @MainActor static func show(_ choices: [QuickChoice]) {
        guard let window = NSApp.currentEvent?.window ?? NSApp.keyWindow else { return }
        let menu = menu(choices, title: "")
        if let event = NSApp.currentEvent, [.leftMouseUp, .leftMouseDown].contains(event.type),
           let view = window.contentView {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        } else if let anchor = window.firstResponder as? NSView ?? window.contentView {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY), in: anchor)
        }
    }
}

extension AudioModel {
    func routeChoices(_ kind: RouteKind) -> [QuickChoice] {
        if refreshing { return [QuickChoice(title: L("Audio", "Refreshing…"), selected: false, enabled: false) {}] }
        var choices = routes(kind).map { route in
            QuickChoice(title: route.name, selected: selected(kind) == route.id) { self.choose(kind, id: route.id) }
        }
        if !choices.contains(where: { $0.selected == true }) {
            choices.append(QuickChoice(title: kind.missing, selected: true, enabled: false) {})
        }
        choices.append(QuickChoice(title: L("Audio", "Refresh"), enabled: !refreshing, action: refresh))
        return choices
    }
}

enum StatusMark {
    // The 0.6.1 tray س in its original 24-point coordinates.
    private static let letter: CGPath = {
        let path = CGMutablePath()
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        path.move(to: CGPoint(x: 4.8, y: 7.86))
        curve(2.9, 8.4, 1.8, 10.11, 1.6, 11.91)
        curve(1, 14.88, 3.5, 16.95, 7.4, 16.95)
        curve(10.6, 16.95, 12.1, 15.51, 12.9, 13.35)
        curve(14.2, 14.34, 16.1, 14.34, 17.6, 13.08)
        curve(19.3, 14.7, 21.7, 14.43, 22.3, 12.63)
        curve(22.9, 11.28, 22.9, 9.12, 22.5, 7.68)
        curve(22.3, 6.87, 21.7, 6.6, 21.1, 6.78)
        curve(20.3, 6.96, 20.3, 7.59, 20.4, 8.4)
        path.addLine(to: CGPoint(x: 20.4, y: 9.93))
        curve(20.4, 10.83, 20.1, 11.46, 19.3, 11.46)
        curve(18.2, 11.46, 17.9, 10.65, 17.9, 9.66)
        path.addLine(to: CGPoint(x: 17.9, y: 8.76))
        curve(17.9, 7.95, 17.4, 7.68, 16.8, 7.68)
        curve(16.1, 7.68, 15.8, 8.13, 15.8, 8.85)
        path.addLine(to: CGPoint(x: 15.8, y: 9.75))
        curve(15.8, 10.83, 15.2, 11.46, 14.4, 11.46)
        curve(13.5, 11.46, 13.1, 10.74, 13.1, 9.75)
        path.addLine(to: CGPoint(x: 13.1, y: 8.94))
        curve(13.1, 8.13, 12.7, 7.77, 12, 7.77)
        curve(11.3, 7.77, 10.9, 8.22, 10.9, 9.03)
        path.addLine(to: CGPoint(x: 10.9, y: 10.83))
        curve(10.9, 13.17, 8.8, 14.52, 6.4, 14.52)
        curve(4, 14.52, 2.9, 13.62, 3, 12.09)
        curve(3.1, 10.56, 3.8, 9.03, 4.8, 7.86)
        path.closeSubpath()
        return path
    }()

    static func image(on: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            if on {
                context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
                context.fillPath()
                context.setBlendMode(.clear)
            }
            // Fit the ink, leaving room for the rounded tile when filtering.
            let scale: CGFloat = on ? 0.76 : 0.94
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -letter.boundingBoxOfPath.midX, y: -letter.boundingBoxOfPath.midY)
            context.addPath(letter)
            context.setLineWidth(0.7)
            context.setLineJoin(.round)
            context.drawPath(using: .fillStroke)
            return true
        }
        image.isTemplate = true
        return image
    }
}
