import SwiftUI

// Focus always exists, but its ring belongs to people who are using the
// keyboard. Tab or an arrow key shows it and a click hides it again.
@MainActor @Observable final class KeyboardUse {
    static let shared = KeyboardUse()
    private(set) var active = NSApp?.isFullKeyboardAccessEnabled ?? false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private(set) var revealingFocus = false

    func reveal() { active = true }

    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            let used: Bool? = event.type != .keyDown ? NSApp.isFullKeyboardAccessEnabled :
                [48, 53, 123, 124, 125, 126].contains(event.keyCode) ? true : nil // Tab, Escape, arrows
            MainActor.assumeIsolated {
                guard let self else { return }
                // The monitor runs before SwiftUI. Keep the first arrow and
                // its repeats from editing a control whose ring was hidden.
                if event.type == .keyDown, !event.isARepeat {
                    self.revealingFocus = !self.active && [123, 124, 125, 126].contains(event.keyCode)
                }
                if let used, self.active != used { self.active = used }
            }
            return event
        }
    }
}

// Custom controls need a key view even when macOS skips buttons on Tab.
// Keep the original control and its accessibility action.
private struct KeyboardControl: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.keyboardScroll) private var scroll
    @Environment(\.keyboardInside) private var inside
    @Namespace private var target
    @FocusState private var focused: Bool
    @State private var atEdge = false
    private let keyboard = KeyboardUse.shared
    var circular: Bool
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .focusable(enabled, interactions: .edit)
            .focusEffectDisabled()
            .focused($focused)
            .id(target)
            .onGeometryChange(for: Bool.self) { view in
                guard let viewport = view.bounds(of: .scrollView) else { return false }
                return viewport.minY > -16 || viewport.maxY < view.size.height + 16
            } action: { atEdge = $0 }
            .onChange(of: focused) {
                if focused && atEdge { scroll?.scrollTo(target, anchor: .center) }
            }
            .overlay {
                if focused && enabled {
                    KeyboardRing(radius: circular ? 500 : inside ?? 9).padding(inside == nil ? -5 : 0)
                }
            }
            .onKeyPress(keys: [.space, .return], phases: .down) { press in
                // Never act on a control that isn't visibly focused.
                guard enabled, keyboard.active, press.modifiers.isEmpty, let action else { return .ignored }
                action()
                return .handled
            }
    }
}

struct KeyboardRing: View {
    @Environment(\.sukutContrast) private var contrast
    private let keyboard = KeyboardUse.shared
    var radius: CGFloat = 9

    var body: some View {
        if keyboard.active {
            RoundedRectangle(cornerRadius: radius, style: radius == 500 ? .circular : .continuous)
                .strokeBorder(contrast == .increased ? Color.primary : .accentColor, lineWidth: 3)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// Toolbars and cards clip their content. The ring stays inside there, with
// this corner radius.
private struct KeyboardInside: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

private struct KeyboardScroll: EnvironmentKey {
    static let defaultValue: ScrollViewProxy? = nil
}

extension EnvironmentValues {
    var keyboardInside: CGFloat? {
        get { self[KeyboardInside.self] }
        set { self[KeyboardInside.self] = newValue }
    }
    var keyboardScroll: ScrollViewProxy? {
        get { self[KeyboardScroll.self] }
        set { self[KeyboardScroll.self] = newValue }
    }
}

extension View {
    func revealKeyboardFocus() -> some View {
        ScrollViewReader { proxy in environment(\.keyboardScroll, proxy) }
    }

    func selectionKeys<Value: Equatable>(_ value: Binding<Value>, in choices: [Value]) -> some View {
        func move(_ delta: Int) {
            guard let current = choices.firstIndex(of: value.wrappedValue), choices.count > 1 else { return }
            value.wrappedValue = choices[(current + delta + choices.count) % choices.count]
        }
        return keyboardControl { move(1) }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                guard !KeyboardUse.shared.revealingFocus else { return .handled }
                let forward = key.key == .downArrow || key.key == (isArabic ? .leftArrow : .rightArrow)
                move(forward ? 1 : -1)
                return .handled
            }
    }

    func keyboardControl(circular: Bool = false, action: (() -> Void)? = nil) -> some View {
        modifier(KeyboardControl(circular: circular, action: action))
    }

    func choiceKeys<Value: Hashable>(_ value: Value, in choices: [Value], columns: Int? = nil,
                                     focus: FocusState<Value?>.Binding, select: @escaping (Value) -> Void) -> some View {
        focused(focus, equals: value)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                guard !KeyboardUse.shared.revealingFocus else { return .handled }
                guard let index = choices.firstIndex(of: value) else { return .ignored }
                let step = columns ?? 1
                let delta = switch press.key {
                case .upArrow: -step
                case .downArrow: step
                case .leftArrow: isArabic ? 1 : -1
                default: isArabic ? -1 : 1
                }
                guard choices.indices.contains(index + delta) else { return .handled }
                let next = choices[index + delta]
                focus.wrappedValue = next
                select(next)
                return .handled
            }
    }
}

struct KeyButtonStyle<Style: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let style: Style
    init(_ style: Style) { self.style = style }
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(style).keyboardControl { configuration.trigger() }
    }
}

struct KeyLinkStyle: PrimitiveButtonStyle {
    // The person's accent color, made darker or lighter only as far as small
    // text needs. Yellow on white would otherwise be unreadable.
    static let color = NSColor(name: nil) { appearance in
        var result = NSColor.linkColor
        appearance.performAsCurrentDrawingAppearance {
            guard let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB),
                  let paper = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) else { return }
            func light(_ color: NSColor) -> Double {
                func linear(_ value: CGFloat) -> Double {
                    value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
            }
            // Include the darkest light tint and lightest dark tint in WindowBackground.surface.
            let dark = light(paper) < 0.18
            let limit: CGFloat = dark ? 0.215 : 0.875
            let edge = light(NSColor(srgbRed: limit, green: limit, blue: limit, alpha: 1))
            let back = dark ? max(edge, light(paper)) : min(edge, light(paper))
            let ink: NSColor = dark ? .white : .black
            for step in 0...20 {
                guard let color = accent.blended(withFraction: Double(step) / 20, of: ink)?.usingColorSpace(.sRGB) else { return }
                result = color
                let front = light(color)
                if (max(front, back) + 0.05) / (min(front, back) + 0.05) >= 4.8 { return }
            }
        }
        return result
    }

    func makeBody(configuration: Configuration) -> some View {
        let ink = Color(nsColor: Self.color)
        Button(configuration).buttonStyle(.link).tint(ink).foregroundStyle(ink)
            .keyboardControl { configuration.trigger() }
    }
}

struct KeySwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch)
            .keyboardControl { configuration.isOn.toggle() }
    }
}
