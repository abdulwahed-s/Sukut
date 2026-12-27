import SwiftUI

struct AppearancePage: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        PageColumn {
            Text(L("Appearance", "Language and Theme")).font(.headline).accessibilityAddTraits(.isHeader)
            Card {
                VStack(alignment: .leading, spacing: preferences.compact ? 9 : 14) {
                    LanguagePicker(inForm: false)
                    Divider()
                    ThemePicker(inForm: false)
                    Divider()
                    BackgroundPicker()
                }
            }
            Text(L("Appearance", "Dock Icon")).font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.top, preferences.compact ? 2 : 6)
            Card { DockPicker() }
        }
        .modifier(LanguageAlert())
    }
}

struct LanguagePicker: View {
    @Environment(Preferences.self) private var preferences
    var inForm = true
    var body: some View {
        @Bindable var preferences = preferences
        let picker = Picker(selection: $preferences.language) {
            Text(L("Core", "System")).tag("")
            Text(L("Settings", "English")).tag("en")
            Text(L("Settings", "العربية")).tag("ar")
        } label: { Label(L("Settings", "Language"), systemImage: "globe").accessibilityHidden(true) }
        .accessibilityLabel(L("Settings", "Language"))
        .keyboardControl {
            let names = [L("Core", "System"), L("Settings", "English"), L("Settings", "العربية")]
            QuickChoice.show(zip(["", "en", "ar"], names).map { value, name in
                QuickChoice(title: name, selected: preferences.language == value) { preferences.language = value }
            })
        }
        if inForm { picker }
        else {
            HStack {
                Label(L("Settings", "Language"), systemImage: "globe").accessibilityHidden(true)
                Spacer()
                picker.labelsHidden().pickerStyle(.menu).fixedSize()
            }
        }
    }
}

struct ThemePicker: View {
    @Environment(Preferences.self) private var preferences
    var inForm = true
    var body: some View {
        @Bindable var preferences = preferences
        let picker = Picker(L("Appearance", "Theme"), selection: $preferences.appearance) {
            Text(L("Core", "System")).tag(0)
            Text(L("Appearance", "Light")).tag(1)
            Text(L("Appearance", "Dark")).tag(2)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
            .selectionKeys($preferences.appearance, in: [0, 1, 2])
        let label = Label(L("Appearance", "Theme"), systemImage: "circle.lefthalf.filled")
        if inForm { LabeledContent { picker } label: { label.accessibilityHidden(true) } }
        else { HStack { label.accessibilityHidden(true); Spacer(); picker } }
    }
}

struct LanguageAlert: ViewModifier {
    @Environment(Preferences.self) private var preferences
    @Environment(AudioModel.self) private var audio
    @Environment(VideoModel.self) private var video
    @Environment(FileModel.self) private var files

    func body(content: Content) -> some View {
        @Bindable var prefs = preferences
        let resume = audio.phase.running && audio.source.isEmpty
        content.alert(L("Settings", "Reopen Sukut to change the language?"), isPresented: $prefs.offerReopen) {
            Button(L("Settings", "Later"), role: .cancel) {}
            Button(L("Settings", "Reopen")) {
                if audio.phase.active {
                    audio.stopThen { preferences.reopen(resumeSystemAudio: resume) }
                } else { preferences.reopen() }
            }.disabled(audio.phase.busy || video.saving || files.saving)
        } message: {
            if files.saving {
                Text(L("Settings", "Finish saving your copies before reopening Sukut."))
            } else if video.saving {
                Text(L("Settings", "Finish saving your video before reopening Sukut."))
            } else if audio.phase.active && !resume {
                Text(L("Settings", "Filtering and video playback will stop. Choose your source and start filtering again after reopening."))
            } else {
                Text(L("Settings", "Reopening Sukut stops video playback. If filtering is on, Sukut will try to resume it."))
            }
        }
        .alert(L("Settings", "Sukut couldn’t reopen. Quit and open it again to change the language."), isPresented: $prefs.reopenFailed) {
            Button(L("Core", "Done")) {}
        }
    }
}

private struct BackgroundPicker: View {
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @State private var hex = ""
    private var dark: Bool { scheme == .dark }
    private var enteredRGB: Int? {
        let digits = hex.dropFirst(hex.first == "#" ? 1 : 0)
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return Int(digits, radix: 16)
    }
    private var current: WindowBackground { preferences.background(dark: dark) }

    private func preview(_ value: WindowBackground) {
        preferences.previewDark = dark
        preferences.previewBackground = value == (dark ? preferences.dark : preferences.light) ? nil : value
    }

    private var color: Binding<Color> {
        Binding(get: { Color(nsColor: Theme.rgb(current.rgb)) }, set: { choice in
            guard current.tinted, let picked = NSColor(choice).usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
            var next = current
            next.rgb = byte(picked.redComponent) << 16 | byte(picked.greenComponent) << 8 | byte(picked.blueComponent)
            preview(next)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(dark ? L("Appearance", "Dark Background") : L("Appearance", "Light Background"), systemImage: "rectangle.fill").accessibilityHidden(true)
                Spacer()
                let tint = Binding(get: { current.tinted }, set: { enabled in
                    var next = current
                    next.tinted = enabled
                    preview(next)
                })
                Picker(dark ? L("Appearance", "Dark Background") : L("Appearance", "Light Background"), selection: tint) {
                    Text(L("Appearance", "Solid")).tag(false)
                    Text(L("Appearance", "Tint")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .selectionKeys(tint, in: [false, true])
            }
            if current.tinted {
                HStack {
                    Label(L("Appearance", "Background Color"), systemImage: "paintpalette").accessibilityHidden(true)
                    Spacer()
                    TextField(L("Appearance", "Hex Color"), text: $hex)
                        .accessibilityLabel(L("Appearance", "Hex Color"))
                        .environment(\.layoutDirection, .leftToRight)
                        .font(.body.monospaced()).frame(width: 90)
                        .onChange(of: current.rgb, initial: true) {
                            hex = String(format: "#%06X", current.rgb)
                        }
                        .onChange(of: hex) {
                            guard let rgb = enteredRGB, current.rgb != rgb else { return }
                            var next = current
                            next.rgb = rgb
                            preview(next)
                        }
                    ColorPicker(L("Appearance", "Background Color"), selection: color, supportsOpacity: false).labelsHidden()
                }
                if enteredRGB == nil {
                    Text(L("Appearance", "Use six hexadecimal digits, for example #2379B5."))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if contrast == .increased {
                    Text(L("Appearance", "Increase Contrast keeps the background neutral.")).foregroundStyle(Color.detail)
                }
            }
            if preferences.previewBackground != nil || (current.tinted && enteredRGB == nil) {
                HStack {
                    Spacer()
                    Button(L("Core", "Cancel")) {
                        preferences.previewBackground = nil
                        hex = String(format: "#%06X", current.rgb)
                    }.keyboardShortcut(.cancelAction)
                    Button(L("Core", "Apply"), action: preferences.commitBackground).keyboardShortcut(.defaultAction)
                        .disabled(current.tinted && enteredRGB == nil)
                }
            }
        }
        .onChange(of: scheme) {
            if preferences.previewDark != dark { preferences.previewBackground = nil }
        }
        .onDisappear { preferences.previewBackground = nil }
    }
}

private struct DockPicker: View {
    @Environment(\.sukutDifferentiate) private var differentiate
    @Environment(Preferences.self) private var preferences
    @Environment(\.sukutContrast) private var contrast
    @FocusState private var markFocus: Int?
    @FocusState private var colorFocus: Int?
    private let order = [4, 5, 0, 1, 2, 3]
    private let designs = [L("Appearance", "Silk"), L("Appearance", "Ripple"), L("Appearance", "Orbit"),
                           L("Appearance", "Starlight"), L("Appearance", "Seen · Wave"), L("Appearance", "Resonance")]
    private let colors = [L("Appearance", "Black"), L("Appearance", "Graphite"), L("Appearance", "Navy"),
                          L("Appearance", "Forest green"), L("Appearance", "Burgundy"), L("Appearance", "Plum"),
                          L("Appearance", "Teal"), L("Appearance", "Orange"), L("Appearance", "Raspberry")]
    private var size: CGFloat { preferences.compact ? 40 : 50 }

    var body: some View {
        VStack(alignment: .leading, spacing: preferences.compact ? 10 : 16) {
            HStack(spacing: 12) {
                icon(preferences.design, size: size + 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(designs[preferences.design] + " · " + colors[preferences.shade]).font(.headline)
                    Text(L("Appearance", "The Dock icon changes while Sukut runs. Finder keeps the original icon."))
                        .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { marks(columns: 1) }.frame(minWidth: 528)
                Grid(horizontalSpacing: 6, verticalSpacing: 10) {
                    GridRow { marks(columns: 3, indices: Array(order.prefix(3))) }
                    GridRow { marks(columns: 3, indices: Array(order.suffix(3))) }
                }
            }
            Divider()
            HStack {
                Text(L("Appearance", "Icon Color")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(L("Appearance", "Restore Default")) { preferences.setIcon(design: 4, shade: 0) }
                    .disabled(preferences.design == 4 && preferences.shade == 0)
            }
            HStack(spacing: preferences.compact ? 3 : 4) {
                ForEach(colors.indices, id: \.self) { index in
                    let selected = preferences.shade == index
                    Button { preferences.setIcon(design: preferences.design, shade: index) } label: {
                        Circle().fill(Color(nsColor: Theme.rgb(SeenMark.colors[index])))
                            .overlay { Circle().strokeBorder(.primary.opacity(0.24)) }
                            .frame(width: 22, height: 22)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                }
                            }
                            .frame(width: 29, height: 30)
                            .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                    }
                    .buttonStyle(QuietButtonStyle(circular: true)).help(colors[index])
                    .choiceKeys(index, in: Array(colors.indices), focus: $colorFocus) {
                        preferences.setIcon(design: preferences.design, shade: $0)
                    }
                    .accessibilityLabel(colors[index]).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder private func marks(columns: Int, indices: [Int]? = nil) -> some View {
        ForEach(indices ?? order, id: \.self) { index in
            let selected = preferences.design == index
            Button { preferences.setIcon(design: index, shade: preferences.shade) } label: {
                VStack(spacing: 7) {
                    icon(index, size: size)
                        .padding(5)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                    .strokeBorder(differentiate ? Color.primary : .accentColor, lineWidth: contrast == .increased || differentiate ? 3 : 2)
                            }
                        }
                    Text(designs[index]).font(.callout).fontWeight(selected ? .semibold : .regular)
                }.frame(maxWidth: .infinity).padding(.vertical, 4)
            }.buttonStyle(QuietButtonStyle()).help(designs[index])
                .choiceKeys(index, in: order, columns: columns, focus: $markFocus) {
                    preferences.setIcon(design: $0, shade: preferences.shade)
                }
                .accessibilityLabel(designs[index]).accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
    private func icon(_ index: Int, size: CGFloat) -> some View {
        Image(nsImage: SeenMark.icon(design: index, shade: preferences.shade))
            .resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}
