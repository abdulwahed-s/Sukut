import SwiftUI

struct PerformanceSheet: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @Environment(Preferences.self) private var preferences
    @State var settings: Performance

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Audio", "Engine Performance")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            HStack {
                Label(L("Audio", "Smart Mode"), systemImage: "brain")
                    .modifier(SmartLabelStyle(enabled: settings.smart)).accessibilityHidden(true)
                Spacer()
                Toggle(L("Audio", "Smart Mode"), isOn: $settings.smart).labelsHidden().toggleStyle(KeySwitchStyle())
            }
            Divider()
            // Both panes participate in sizing. Switching modes never moves
            // the sheet, its switch or the default and cancel buttons.
            ViewThatFits(in: .vertical) {
                performance.fixedSize(horizontal: false, vertical: true)
                ScrollView { performance }.focusable(true, interactions: .edit).frame(height: 216)
            }
            .frame(maxHeight: 216).fixedSize(horizontal: false, vertical: true)
            .revealKeyboardFocus()
            HStack {
                Spacer()
                Button(L("Core", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Core", "Apply")) { audio.apply(settings); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(audio.phase.busy)
            }
        }
        .padding(22).frame(width: 440)
        .animation(reduceMotion || !preferences.animations ? nil : .easeInOut(duration: 0.2), value: settings.smart)
    }

    private var performance: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Audio", "Sukut measures your Mac’s speed when filtering starts and adjusts buffering and CPU use as the workload changes."))
                Text(L("Audio", "Turn off Smart Mode to adjust these manual settings."))
                    .foregroundStyle(Color.detail)
                VStack(spacing: 8) {
                    summary(L("Audio", "Audio Buffering"), settings.profile.title)
                    summary(L("Audio", "CPU Saving"), Performance.cpuNames[settings.cpu])
                }.padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .opacity(settings.smart ? 1 : 0).accessibilityHidden(!settings.smart)
            manual
                .mask(alignment: .top) { Rectangle().scaleEffect(x: 1, y: settings.smart ? 0 : 1, anchor: .top) }
                .opacity(settings.smart ? 0 : 1)
                .disabled(settings.smart).allowsHitTesting(!settings.smart).accessibilityHidden(settings.smart)
        }
    }

    private func summary(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).foregroundStyle(Color.detail)
        }.accessibilityElement(children: .combine)
    }

    private var manual: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Audio", "Audio Buffering")).font(.headline).accessibilityHidden(true)
            Picker(L("Audio", "Audio Buffering"), selection: $settings.profile) {
                ForEach(Profile.allCases) { profile in Text(profile.title).tag(profile) }
            }.labelsHidden().pickerStyle(.segmented)
                .selectionKeys($settings.profile, in: Profile.allCases)
            Text(L("Audio", "CPU Saving")).font(.headline).accessibilityHidden(true)
            Picker(L("Audio", "CPU Saving"), selection: $settings.cpu) {
                ForEach(0..<4, id: \.self) { index in Text(Performance.cpuNames[index]).tag(index) }
            }.labelsHidden().pickerStyle(.segmented)
                .selectionKeys($settings.cpu, in: Array(Performance.cpuNames.indices))
            Text(L("Audio", "Try more buffering before CPU saving. CPU saving can let more music through."))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.detail)
        }
    }
}

struct AudioHelp: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Audio", "Audio Help")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    entry(L("Audio", "Audio Mode"), L("Audio", "Choose a mode, then press the power button to start. Choosing a mode alone won’t start filtering."))
                    entry(AudioMode.musicFilter.title, L("Audio", "Keeps speech and other sounds. Some instruments may still be audible."))
                    entry(AudioMode.customMix.title, audio.advanced ?
                          L("Audio", "Adjust Voice, Music and Background separately. Move one step below −20 dB to mute a channel.") :
                          L("Audio", "Lower Background Level for quieter surroundings or raise it for more ambience."))
                    entry(AudioMode.strict.title, L("Audio", "Keeps speech and mutes music and background sounds. Some effects may disappear."))
                    entry(L("Audio", "Smart Mode"), L("Audio", "Sukut measures your Mac’s speed when filtering starts and adjusts buffering and CPU use as the workload changes."))
                    entry(L("Audio", "Audio Buffering"), L("Audio", "Start with Balanced. Try Lowest for less delay, High or Maximum for fewer gaps. Extra buffering can put sound behind video. Changing the profile briefly restarts playback."))
                    entry(L("Audio", "CPU Saving"), L("Audio", "Off gives the best quality. If Maximum buffering still leaves gaps, try Light, then Moderate or Maximum. More music may pass through."))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 270).focusable(true, interactions: .edit)
            HStack { Spacer(); Button(L("Core", "Done")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(22).frame(width: 460).onExitCommand { dismiss() }
    }
    private func entry(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(description).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AccessSheet: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var incorrect = ""
    @State private var remaining = 0
    @FocusState private var focused: Bool

    private var lockMessage: String {
        let time = String(format: "%d:%02d", remaining / 60, remaining % 60)
        return L("Audio", "Too many attempts. Try again in %@.", isolated(time))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Audio", "Advanced Custom Mix")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(L("Audio", "Adjust Voice, Music and Background separately. Move one step below −20 dB to mute a channel."))
                .fixedSize(horizontal: false, vertical: true)
            if remaining > 0 {
                Text(lockMessage).monospacedDigit().foregroundStyle(Color.detail)
                    .task {
                        while remaining > 0 {
                            do { try await Task.sleep(for: .seconds(1)) } catch { return }
                            remaining = audio.lockSeconds
                        }
                    }
            } else {
                SecureField(L("Audio", "Access Code"), text: $code).focused($focused)
                    .accessibilityLabel(L("Audio", "Access Code"))
                    .environment(\.layoutDirection, .leftToRight)
                    .onAppear { focused = true }
                if !incorrect.isEmpty { Text(incorrect).foregroundStyle(.primary) }
            }
            HStack {
                Spacer()
                Button(L("Core", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                if remaining == 0 {
                    Button(L("Audio", "Unlock")) {
                        let unlocked = audio.unlock(code)
                        code = ""
                        guard !unlocked else { return }
                        remaining = audio.lockSeconds
                        incorrect = remaining > 0 ? "" : L("Audio", "Incorrect code. Attempts remaining: %d", audio.attemptsRemaining)
                        announce(remaining > 0 ? lockMessage : incorrect)
                        focused = remaining == 0
                    }.keyboardShortcut(.defaultAction).disabled(code.isEmpty)
                }
            }
        }.padding(24).frame(width: 390)
            .onAppear { remaining = audio.lockSeconds }
    }
}
