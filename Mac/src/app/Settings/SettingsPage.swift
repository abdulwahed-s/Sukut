import SwiftUI
import ServiceManagement

enum AudioPrivacy {
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct SettingsPage: View {
    @Environment(Preferences.self) private var preferences
    @Environment(AudioModel.self) private var audio
    @Environment(Navigation.self) private var navigation
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @Environment(\.keyboardScroll) private var scroll
    @Namespace private var privacyRow
    @FocusState private var privacyFocused: Bool
    @State private var confirmReset = false

    var body: some View {
        @Bindable var prefs = preferences
        @Bindable var audio = audio
        Form {
            Section(Page.audio.title) {
                Toggle(isOn: $audio.amplify) {
                    Text(L("Settings", "Audio Amplification")).accessibilityHidden(true)
                    Text(L("Settings", "Boost quiet audio. Loud peaks are limited automatically.")).foregroundStyle(Color.detail)
                }.accessibilityLabel(L("Settings", "Audio Amplification"))
                LevelSlider(title: L("Settings", "Gain"), symbol: "speaker.wave.3",
                            value: $audio.amplification, range: 0...20)
                    .disabled(!audio.amplify)
            }
            Section(Page.appearance.title) {
                LanguagePicker()
                ThemePicker()
                Toggle(isOn: $prefs.compact) {
                    Text(L("Settings", "Compact Layout")).accessibilityHidden(true)
                }.accessibilityLabel(L("Settings", "Compact Layout"))
                Toggle(isOn: $prefs.animations) {
                    Text(L("Settings", "Animations")).accessibilityHidden(true)
                    if reduceMotion { Text(L("Settings", "Reduce Motion is on in macOS.")).foregroundStyle(Color.detail) }
                }.accessibilityLabel(L("Settings", "Animations"))
            }
            Section(L("Settings", "Startup and Closing")) {
                login
                Toggle(isOn: $audio.filterOnOpen) {
                    Text(L("Settings", "Start Filtering When Sukut Opens")).accessibilityHidden(true)
                    Text(audio.source.isEmpty ?
                         L("Settings", "Filter all system audio, including at login. Choosing one app turns this off.") :
                         L("Settings", "Choose All System Audio to start filtering automatically.")).foregroundStyle(Color.detail)
                }.disabled(!audio.source.isEmpty)
                    .accessibilityLabel(L("Settings", "Start Filtering When Sukut Opens"))
                Toggle(isOn: $prefs.keepRunning) {
                    Text(L("Settings", "Keep Running in the Menu Bar")).accessibilityHidden(true)
                    Text(preferences.keepRunning ?
                         L("Settings", "Close the window without stopping filtering. Quit Sukut to restore the original sound.") :
                         L("Settings", "Closing the main window quits Sukut and restores the original sound.")).foregroundStyle(Color.detail)
                }.accessibilityLabel(L("Settings", "Keep Running in the Menu Bar"))
            }
            Section(L("Settings", "Setup and Privacy")) {
                ViewThatFits(in: .horizontal) {
                    HStack { permission.fixedSize(); Spacer(); privacyButton.fixedSize() }
                    VStack(alignment: .leading, spacing: 8) { permission; privacyButton }
                }
                .id(privacyRow)
                .onChange(of: privacyFocused) {
                    if privacyFocused { scroll?.scrollTo(privacyRow, anchor: .center) }
                }
                Button(L("Settings", "Show Setup Guide")) { navigation.setup = true }
            }
            Section {
                Button(L("Settings", "Reset Settings…"), role: .destructive) { confirmReset = true }
                    .disabled(audio.phase.active || audio.phase.busy)
                if audio.phase.active || audio.phase.busy {
                    Text(L("Settings", "Stop filtering before resetting settings.")).foregroundStyle(Color.detail)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .toggleStyle(KeySwitchStyle())
        .environment(\.defaultMinListRowHeight, preferences.compact ? 30 : 39)
        .transaction { if !preferences.animations || reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
        .modifier(LanguageAlert())
        .alert(L("Settings", "Reset Sukut settings?"), isPresented: $confirmReset) {
            Button(L("Core", "Cancel"), role: .cancel) {}
            Button(L("Settings", "Reset Settings"), role: .destructive) {
                guard !audio.phase.active, !audio.phase.busy else { return }
                audio.resetSettings()
                preferences.reset()
            }.disabled(audio.phase.active || audio.phase.busy)
        } message: {
            Text(L("Settings", "Restore the default mix, all system audio, default output, appearance and startup options. Your files and macOS permissions won’t change."))
        }
        .onAppear { preferences.refreshLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            preferences.refreshLogin()
        }
    }

    @ViewBuilder private var login: some View {
        if preferences.login == .requiresApproval {
            VStack(alignment: .leading, spacing: 8) {
                Label(L("Settings", "Open at Login needs approval in macOS."), systemImage: "exclamationmark.triangle")
                HStack {
                    Button(L("Settings", "Open Login Items"), action: SMAppService.openSystemSettingsLoginItems)
                    Button(L("Settings", "Turn Off")) { preferences.setLogin(false) }
                }
            }
        } else {
            Toggle(isOn: Binding(get: { preferences.login == .enabled }, set: preferences.setLogin)) {
                Text(L("Settings", "Open at Login")).accessibilityHidden(true)
            }.accessibilityLabel(L("Settings", "Open at Login"))
        }
        if !preferences.loginError.isEmpty {
            Text(preferences.loginError).foregroundStyle(Color.detail)
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Settings", "System Audio Recording"))
            Text(permissionStatus).font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var permissionStatus: String {
        if audio.phase == .warning || (audio.phase == .failed && audio.recovery == .permission) {
            return L("Settings", "No audio received. Check Sukut’s permission.")
        }
        if audio.phase == .standby { return audio.phase.title }
        if audio.phase == .on { return L("Settings", "Audio session running. If you hear silence, check permission.") }
        return L("Settings", "Start filtering while sound is playing to check access.")
    }

    private var privacyButton: some View {
        Button(L("Audio", "Open System Settings"), action: AudioPrivacy.openSettings).focused($privacyFocused)
    }
}
