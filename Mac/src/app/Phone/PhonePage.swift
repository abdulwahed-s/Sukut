import SwiftUI

enum PhoneFocus { case setup, activate, install, usb, back }

struct PhonePage: View {
    @Environment(PhoneModel.self) private var phone
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @State private var window: NSWindow?
    @State private var showing = false
    @State private var step = 0
    @State private var help = false
    @State private var shortcut = false
    @FocusState private var focus: PhoneFocus?
    @State private var returnFocus: PhoneFocus?

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 580
            let compact = preferences.compact || geometry.size.height < 590
            ScrollViewReader { reader in
                PageColumn {
                    if help {
                        USBHelp(focus: $focus) { help = false }
                    } else if step == 0 {
                        hero(compact: compact, narrow: narrow).disabled(phone.confirmation != nil)
                    } else {
                        PhoneGuide(focus: $focus, step: step, shortcut: shortcut, compact: compact, narrow: narrow,
                                   back: back, next: next)
                    }
                    PhoneStatus().id("phoneStatus")
                    if step == 0 && !help { actions(narrow: narrow, compact: compact) }
                    if !help {
                        Button { help = true } label: {
                            Label(L("Phone", "USB Connection Help"), systemImage: "questionmark.circle")
                        }.buttonStyle(KeyLinkStyle())
                            .accessibilityLabel(L("Phone", "USB Connection Help"))
                            .disabled(phone.confirmation != nil).focused($focus, equals: .usb)
                    }
                }
                .onKeyPress(.escape) {
                    guard phone.confirmation != nil || help || step > 0 else { return .ignored }
                    escape()
                    return .handled
                }
                .task(id: returnFocus) {
                    guard let returnFocus else { return }
                    // Apply focus after the new controls join the key view loop.
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled else { return }
                    window?.contentView?.layoutSubtreeIfNeeded()
                    window?.recalculateKeyViewLoop()
                    focus = returnFocus
                    self.returnFocus = nil
                }
                .onChange(of: phone.action) {
                    if phone.busy { reader.scrollTo("phoneStatus") }
                }
                .onChange(of: phone.confirmation?.action) {
                    if phone.confirmation != nil { reader.scrollTo("phoneStatus") }
                }
                .onChange(of: phone.message) {
                    if !phone.message.isEmpty { reader.scrollTo("phoneStatus") }
                }
            }
        }
        .onExitCommand(perform: escape)
        .onChange(of: help) { returnFocus = help ? .back : .usb }
        .onChange(of: step) { old, new in
            if old == 0 && new != 0 { returnFocus = .back }
        }
        .onChange(of: phone.suggestedStep) { old, new in
            // Follow new evidence only. Back remains usable to review earlier instructions.
            if !shortcut, !help, step > 0, new > old, step < new { step = new }
        }
        .background(WindowReader { window = $0; visibility() })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) {
            if $0.object as? NSWindow === window { visibility() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) {
            if $0.object as? NSWindow === window { hide(); window = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in hide() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didUnhideNotification)) { _ in visibility() }
        .onDisappear { hide(); window = nil }
        .task(id: showing) {
            guard showing else { return }
            #if SUKUT_PREVIEW
            if await PhonePreview.start(phone, window: window, step: { step = $0 }, help: { help = true }) { return }
            #endif
            phone.setVisible(true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard showing, window?.isVisible == true, window?.occlusionState.contains(.visible) == true,
                      window?.isMiniaturized == false, !NSApp.isHidden else { continue }
                await phone.scan()
            }
        }
    }

    private func visibility() {
        #if SUKUT_PREVIEW
        if PhonePreview.enabled { showing = true; return }
        #endif
        if let window, window.isVisible, window.occlusionState.contains(.visible), !window.isMiniaturized, !NSApp.isHidden {
            showing = true
        } else { hide() }
    }

    private func hide() {
        showing = false
        phone.setVisible(false)
    }

    private func escape() {
        if phone.confirmation != nil { phone.cancel() }
        else if help { help = false }
        else if step > 0 { close() }
    }

    private func close() {
        let destination: PhoneFocus = shortcut ? (step == 4 ? .activate : .install) : .setup
        shortcut = false
        step = 0
        returnFocus = destination
    }

    private func back() {
        if shortcut || step == 1 { close() } else { step -= 1 }
    }

    private func next() {
        if step == 4 { close() } else { step += 1 }
    }

    private func hero(compact: Bool, narrow: Bool) -> some View {
        let title = L("Phone", "Set Up a Phone")
        let detail = L("Phone", "Connect your Android phone, install Sukut and activate it over USB.")
        return Button {
            shortcut = false
            step = phone.suggestedStep
        } label: {
            Card(tint: AudioMode.musicFilter.color(scheme), padding: compact || narrow ? 14 : 22) {
                HStack(spacing: narrow ? 10 : 20) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title).font(.title2.bold())
                        Text(detail).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    PhoneHeroArt(small: compact || narrow)
                    Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(QuietButtonStyle()).focused($focus, equals: .setup)
            .accessibilityLabel(title).accessibilityHint(detail)
    }

    private func actions(narrow: Bool, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Phone", "Quick Actions")).font(.headline).accessibilityAddTraits(.isHeader)
            let row = narrow ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            row {
                choice(phone.ready ? L("Phone", "Start on Your Phone") : L("Phone", "Activate Sukut"),
                       "bolt", .customMix, compact, forward: true) {
                    shortcut = true
                    step = 4
                }.focused($focus, equals: .activate)
                choice(L("Phone", "Install or Update Sukut"), "arrow.down.circle", .strict, compact, forward: true) {
                    shortcut = true
                    step = 3
                }.focused($focus, equals: .install)
            }
            row {
                choice(L("Phone", "Open on Phone"), "arrow.up.forward.app", .musicFilter, compact, enabled: phone.installed) {
                    phone.run(.open)
                }
                choice(L("Phone", "Deactivate…"), "stop.circle", nil, compact, enabled: phone.ready) {
                    phone.run(.deactivate)
                }
            }
        }
    }

    private func choice(_ title: String, _ symbol: String, _ mode: AudioMode?, _ compact: Bool,
                        forward: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        let available = enabled && !phone.busy && phone.confirmation == nil
        let tint = available ? mode?.color(scheme) ?? .secondary : Color(nsColor: .disabledControlTextColor)
        return Button(action: action) {
            Card(padding: compact ? 11 : 16) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                        .foregroundStyle(tint).frame(width: 22, height: 22)
                    Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if forward {
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(available ? Color.primary : .secondary)
            }
        }.buttonStyle(QuietButtonStyle()).disabled(!available).accessibilityLabel(title)
    }
}
