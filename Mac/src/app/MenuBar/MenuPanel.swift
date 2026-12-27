import SwiftUI

struct MenuPanel: View {
    @Environment(AudioModel.self) private var audio
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @FocusState private var powerFocused: Bool
    let controller: MenuBarController
    let availableHeight: CGFloat

    var body: some View {
        ViewThatFits(in: .vertical) {
            controls.fixedSize(horizontal: false, vertical: true)
            ScrollView { controls }.frame(height: availableHeight)
        }
        .revealKeyboardFocus()
        .frame(width: 328)
        .frame(maxHeight: availableHeight)
        .fixedSize(horizontal: true, vertical: true)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            controller.resize(to: size)
        }
        .onExitCommand(perform: controller.dismiss)
        .onAppear { powerFocused = true }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            power
            if !audio.message.isEmpty {
                AudioNotice(openSettings: controller.openPrivacy)
            }
            ModeChoices()
            if audio.mode == .customMix { MixSliders(small: true) }
            Divider()
            VStack(spacing: 4) {
                RouteMenus()
                QuickMenu(title: L("MenuBar", "Performance"), value: audio.performance.title,
                          symbol: audio.performance.smart ? "brain" : "slider.horizontal.3",
                          choices: controller.performanceChoices)
            }.disabled(audio.phase.busy)
            Divider()
            HStack(spacing: 8) {
                Button(L("MenuBar", "Open Sukut"), action: controller.openWindow)
                Button(L("Video", "Open Video…"), action: controller.openVideo).disabled(controller.video.saving)
                Spacer(minLength: 0)
                Button(L("MenuBar", "Quit"), action: controller.quit)
                    .accessibilityLabel(L("MenuBar", "Quit Sukut"))
            }
        }.padding(15)
    }

    private var power: some View {
        let phase = audio.phase
        let action = phase == .sourceMissing ? L("Audio", "Choose Source") : audio.powerTitle
        let tint = audio.mode.color(scheme, power: true)
        let settings = WaveSettings(audio: audio, scheme: scheme, contrast: contrast,
                                    motion: preferences.animations && !reduceMotion)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(phase.title).font(.system(size: 15, weight: .semibold))
                Text(audio.mode.title).foregroundStyle(Color.detail)
            }.fixedSize().padding(.trailing, 8).accessibilityHidden(true)
            WaveView(settings: settings).frame(height: 40).accessibilityHidden(true)
            Button {
                if phase == .sourceMissing { QuickChoice.show(audio.routeChoices(.source)) }
                else { audio.toggle() }
            } label: {
                ZStack {
                    Circle().fill(phase.running ? tint : Color(nsColor: .controlBackgroundColor))
                    Circle().strokeBorder(tint, lineWidth: contrast == .increased ? 3 : 1.8)
                    if phase.running {
                        Pillars(settings: settings).frame(width: 24, height: 23)
                    } else {
                        Image(systemName: phase == .sourceMissing ? "macwindow" : audio.canStop ? "stop.fill" : "power")
                            .font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                    }
                }.frame(width: 48, height: 48)
            }.buttonStyle(QuietButtonStyle(circular: true))
                .disabled(phase == .stopping)
                .focused($powerFocused)
                .help(action)
                .accessibilityLabel(action).accessibilityValue(phase.title)
                .accessibilityHint(audio.mode.title)
        }
    }

}

struct AudioNotice: View {
    @Environment(AudioModel.self) private var audio
    var openSettings: () -> Void = AudioPrivacy.openSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(audio.message).fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if audio.recovery == .permission {
                Button(L("Audio", "Open System Settings"), action: openSettings)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ModeChoices: View {
    @FocusState private var focused: AudioMode?
    @Environment(AudioModel.self) private var audio
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 7) {
            ForEach(AudioMode.allCases) { mode in
                let selected = audio.mode == mode
                let tint = mode.color(scheme)
                let detail = mode.detail(advanced: audio.advanced)
                Button { audio.select(mode) } label: {
                    Card(tint: selected ? tint : nil, selected: selected, padding: 6) {
                        VStack(spacing: 5) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(tint).frame(height: 21)
                            Text(mode.title).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.vertical, 3)
                    }
                }
                .buttonStyle(QuietButtonStyle())
                .choiceKeys(mode, in: AudioMode.allCases, focus: $focused, select: audio.select)
                .accessibilityLabel(mode.title).accessibilityHint(detail)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(detail)
            }
        }
    }
}

struct RouteMenus: View {
    @Environment(AudioModel.self) private var audio
    var body: some View {
        ForEach([RouteKind.source, .output]) { kind in
            QuickMenu(title: kind.title, value: audio.routeName(kind), symbol: kind.symbol, choices: audio.routeChoices(kind))
                .disabled(audio.phase.busy)
        }
        if !audio.routeError.isEmpty {
            Text(audio.routeError).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct QuickMenu: View {
    let title: String
    let value: String
    let symbol: String
    let choices: [QuickChoice]
    var body: some View {
        Button { QuickChoice.show(choices) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                ViewThatFits(in: .horizontal) {
                    HStack { Text(title).fixedSize(); Spacer(); Text(value).fixedSize() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(value).foregroundStyle(Color.detail)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.down").font(.caption)
            }
            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            .padding(.horizontal, 4).frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(KeyButtonStyle(.plain))
        .accessibilityLabel(title).accessibilityValue(value).help(value)
    }
}

struct QuickMenuItems: View {
    let choices: [QuickChoice]
    var body: some View {
        ForEach(choices.indices, id: \.self) { i in
            let choice = choices[i]
            if let selected = choice.selected {
                Toggle(choice.title, isOn: Binding(get: { selected }, set: { _ in choice.action() }))
                    .disabled(!choice.enabled)
            } else {
                Divider()
                Button(choice.title, action: choice.action).disabled(!choice.enabled)
            }
        }
    }
}
