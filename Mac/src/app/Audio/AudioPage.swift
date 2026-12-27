import SwiftUI

struct SmartLabelStyle: ViewModifier {
    let enabled: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast

    func body(content: Content) -> some View {
        if enabled && contrast == .standard {
            let palette = scheme == .dark
                ? [0x81BDFF, 0xC9A2FF, 0xFFA6CD, 0xFFC084]
                : [0x135399, 0x6635A0, 0x97255D, 0x8A430D]
            content.foregroundStyle(LinearGradient(colors: palette.map { Color(nsColor: Theme.rgb($0)) },
                                                   startPoint: .leading, endPoint: .trailing))
        } else {
            content
        }
    }
}

struct AudioPage: View {
    @Environment(AudioModel.self) private var audio
    @Environment(VideoModel.self) private var video
    @Environment(Navigation.self) private var navigation
    @Environment(Preferences.self) private var preferences
    @State private var picker: RouteKind?
    @State private var recoveryPicker: RouteKind?
    @FocusState private var modeFocus: AudioMode?

    var body: some View {
        @Bindable var audio = audio
        @Bindable var navigation = navigation
        GeometryReader { geometry in
            let compact = preferences.compact || geometry.size.height < 590
            let narrow = geometry.size.width < 570
            let margin: CGFloat = narrow || compact ? 16 : Theme.margin
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 12 : 18) {
                    VStack(spacing: 10) {
                        PowerCard(compact: compact)
                        if audio.phase == .stopping && !audio.message.isEmpty {
                            Text(audio.message).foregroundStyle(Color.detail)
                        } else if !audio.message.isEmpty { recoveryRow }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text(L("Audio", "Audio Mode")).font(.headline).accessibilityAddTraits(.isHeader)
                            Button { navigation.audioHelp = true } label: {
                                Image(systemName: "info.circle")
                            }.buttonStyle(KeyButtonStyle(.plain)).foregroundStyle(.secondary)
                                .help(L("Audio", "About Audio Modes")).accessibilityLabel(L("Audio", "About Audio Modes"))
                        }
                        let layout = narrow ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            ForEach(AudioMode.allCases) { mode in
                                ModeCard(mode: mode, focus: $modeFocus, narrow: narrow, compact: compact,
                                         wraps: geometry.size.width < (audio.advanced ? 780 : 700))
                            }
                        }
                        if audio.mode == .customMix { Card(padding: 14) { MixSliders() } }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Audio", "Playback")).font(.headline).accessibilityAddTraits(.isHeader)
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                routeButton(.source)
                                Divider().padding(.leading, 48)
                                routeButton(.output)
                            }.environment(\.keyboardInside, Theme.radius)
                        }
                    }
                    Button(action: video.choose) {
                        Label(L("Video", "Open Video…"), systemImage: "play.rectangle")
                    }.buttonStyle(KeyLinkStyle()).accessibilityLabel(L("Video", "Open Video…")).help(L("Video", "Choose a video or sound file. It stays on this Mac."))
                }
                .frame(maxWidth: 880, alignment: .leading)
                .padding(margin)
                .frame(maxWidth: .infinity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !audio.phase.busy && (!audio.source.isEmpty || !audio.output.isEmpty) { audio.refresh() }
        }
        .sheet(isPresented: $audio.asksForCode) { AccessSheet() }
        .sheet(isPresented: $navigation.performance) { PerformanceSheet(settings: audio.performance) }
        .sheet(isPresented: $navigation.audioHelp) { AudioHelp() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Group {
                    Button { navigation.audioHelp = true } label: {
                        Label(L("Audio", "Audio Help"), systemImage: "questionmark.circle")
                    }.help(L("Audio", "Audio modes and performance"))
                    Button { navigation.performance = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: audio.performance.smart ? "brain" : "slider.horizontal.3")
                                .modifier(SmartLabelStyle(enabled: audio.performance.smart))
                            Text(audio.performance.title).modifier(SmartLabelStyle(enabled: audio.performance.smart))
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.help(L("Audio", "Engine Performance")).accessibilityLabel(L("Audio", "Engine Performance"))
                        .accessibilityValue(audio.performance.title)
                }.environment(\.keyboardInside, 500)
            }
        }
    }

    private func routeButton(_ kind: RouteKind) -> some View {
        let shown = Binding(get: { picker == kind }, set: { open in
            if open { picker = kind } else if picker == kind { picker = nil }
        })
        return Button { picker = kind } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.symbol).font(.system(size: 16)).frame(width: 20)
                Text(kind.title).layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text(audio.routeName(kind)).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .foregroundStyle(Color.detail)
                .popover(isPresented: shown) { RoutePicker(kind: kind).environment(\.keyboardInside, nil) }
            }.padding(.horizontal, 16).padding(.vertical, 7).frame(minHeight: preferences.compact ? 40 : 49)
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(audio.phase.busy)
        .accessibilityLabel(kind.title).accessibilityValue(audio.routeName(kind))
        .help(audio.routeName(kind))
        .accessibilityHint(L("Audio", "Choose a different route"))
        .contextMenu {
            Button(L("Audio", "Refresh")) { audio.refresh() }
            Button(kind.automatic) { audio.choose(kind, id: "") }
        }
    }

    private var recoveryRow: some View {
        let action: String
        switch audio.recovery {
        case .permission: action = L("Audio", "Open System Settings")
        case .source: action = L("Audio", "Choose Source")
        case .output: action = L("Audio", "Choose Output")
        default: action = L("Audio", "Try Again")
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { recoveryMessage; Spacer(); recoveryButton(action) }.fixedSize()
            VStack(alignment: .leading, spacing: 8) { recoveryMessage; recoveryButton(action) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var recoveryMessage: some View {
        Label {
            Text(audio.message).fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
    }
    private func recoveryButton(_ title: String) -> some View {
        Button(title) {
            switch audio.recovery {
            case .permission:
                AudioPrivacy.openSettings()
            case .source: recoveryPicker = .source
            case .output: recoveryPicker = .output
            default: audio.start()
            }
        }.popover(item: $recoveryPicker) { kind in RoutePicker(kind: kind) }
    }
}

private struct ModeCard: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.colorScheme) private var scheme
    let mode: AudioMode
    let focus: FocusState<AudioMode?>.Binding
    let narrow: Bool
    let compact: Bool
    let wraps: Bool

    var body: some View {
        let selected = mode == audio.mode
        let tint = mode.color(scheme)
        let symbol = mode.symbol
        let detail = mode.detail(advanced: audio.advanced)
        Button { audio.pressMode(mode) } label: {
            Card(tint: selected ? tint : nil, selected: selected, padding: compact || narrow ? 11 : 16) {
                let layout = narrow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 11))
                layout {
                    Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(tint)
                        .frame(width: 25, height: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mode.title).font(.system(size: 14, weight: .semibold))
                        Text(detail).font(.callout).foregroundStyle(Color.detail)
                            .lineLimit((!narrow && wraps ? 2 : 1)...).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .choiceKeys(mode, in: AudioMode.allCases, focus: focus, select: audio.select)
        .accessibilityLabel(mode.title).accessibilityHint(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
