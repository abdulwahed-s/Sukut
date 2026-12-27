import SwiftUI

enum SetupHistory {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static var upgrade: Bool {
        let d = UserDefaults.standard
        guard d.bool(forKey: "setupSeen"), !CommandLine.arguments.contains("-setupSeen") else { return false }
        let last = d.string(forKey: "welcomeVersion") ?? "0"
        return version.compare(last, options: .numeric) == .orderedDescending
    }
    static var initialStep: Int {
        let d = UserDefaults.standard
        // Only an interrupted first run resumes in the middle of the guide.
        if d.bool(forKey: "setupSeen") && !CommandLine.arguments.contains("-setupStep") { return 0 }
        return min(2, max(0, d.integer(forKey: "setupStep")))
    }
    static func finish() {
        let d = UserDefaults.standard
        d.set(true, forKey: "setupSeen")
        d.removeObject(forKey: "setupStep")
        d.set(version, forKey: "welcomeVersion")
    }
}

struct SetupPage: View {
    @Environment(Navigation.self) private var navigation
    @Environment(AudioModel.self) private var audio
    @Environment(Preferences.self) private var preferences
    @State private var step = SetupHistory.initialStep
    #if SUKUT_PREVIEW
    @State private var tour = UserDefaults.standard.bool(forKey: "previewTour")
    #else
    @State private var tour = false
    #endif
    @AccessibilityFocusState private var readingTitle: Bool
    @FocusState private var tourButton: Bool
    @FocusState private var tourDone: Bool
    @State private var choosingSource = false

    private var title: String {
        if tour { return L("Setup", "A quick tour") }
        switch step {
        case 0: return L("Setup", "Welcome to Sukut")
        case 1: return L("Settings", "System Audio Recording")
        default: return L("Setup", "Choose a mode")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                if tour || step != 0 { SeenMark(size: 48) }
                VStack(alignment: .leading, spacing: 3) {
                    if !tour {
                        Text(L("Setup", "Step %d of 3", step + 1)).foregroundStyle(Color.detail)
                    }
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($readingTitle)
                }
            }
            if !tour && step == 0 { WaveHero(small: true) }
            let limit: CGFloat = !tour && step == 0 ? 174 : 210
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content.padding(3) }.focusable(true, interactions: .edit).frame(height: limit)
            }.id(tour ? -1 : step).focusSection().revealKeyboardFocus().frame(maxHeight: limit)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            if tour {
                HStack {
                    Spacer()
                    Button(L("Core", "Done")) { tour = false }
                        .buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction)
                        .focused($tourDone)
                        .task { await Task.yield(); tourDone = true }
                }
            } else { footer }
        }
        .padding(20).frame(width: 478)
        .buttonStyle(KeyButtonStyle(.automatic))
        .interactiveDismissDisabled()
        .modifier(LanguageAlert())
        .onAppear { audio.refresh() }
        .onChange(of: navigation.setupCloseRequests) { close() }
        .onChange(of: step) {
            if !UserDefaults.standard.bool(forKey: "setupSeen") {
                UserDefaults.standard.set(step, forKey: "setupStep")
            }
            readingTitle = true
        }
        .onChange(of: tour) {
            readingTitle = true
            if !tour { Task { await Task.yield(); tourButton = true } }
        }
        .onExitCommand(perform: close)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 13) {
            if tour {
                Label(L("Setup", "Choose a mode on the Audio page. Use the round power button to start or stop filtering."), systemImage: "power")
                Label(L("Setup", "Click س in the menu bar for quick controls. Control-click it for a menu."), systemImage: "menubar.rectangle")
                Label(preferences.keepRunning ?
                    L("Settings", "Close the window without stopping filtering. Quit Sukut to restore the original sound.") :
                    L("Settings", "Closing the main window quits Sukut and restores the original sound."), systemImage: "macwindow")
                Label(L("Setup", "When nothing is playing, Sukut rests to save power."), systemImage: "moon")
            } else if step == 0 {
                Text(L("Setup", "Sukut filters music from your apps so you can hear speech more clearly."))
                    .font(.title3)
                Label(L("Setup", "Your audio stays on this Mac."), systemImage: "lock")
                Card { LanguagePicker(inForm: false) }
                Button(L("Setup", "Take a Quick Tour")) { tour = true }
                    .buttonStyle(KeyLinkStyle()).accessibilityLabel(L("Setup", "Take a Quick Tour"))
                    .focused($tourButton)
            } else if step == 1 {
                Text(L("Setup", "Sukut needs access to the sound your apps play. It doesn’t record your screen or use your microphone."))
                Text(L("Setup", "Play something with speech. When you press Start Filtering in the next step, allow system audio recording if macOS asks."))
                    .foregroundStyle(Color.detail)
                Card(padding: 8) {
                    VStack(spacing: 2) { RouteMenus() }
                }
                if !audio.message.isEmpty { AudioNotice() }
            } else {
                ModeChoices()
                Text(audio.mode.detail(advanced: audio.advanced))
                    .fontWeight(.medium)
                if !audio.message.isEmpty {
                    AudioNotice()
                } else if audio.phase == .standby {
                    Text(audio.phase.title)
                } else if audio.phase == .on {
                    Label(L("Settings", "Audio session running. If you hear silence, check permission."), systemImage: "waveform")
                } else if audio.phase.busy {
                    Text(audio.phase.title)
                } else {
                    Text(L("Setup", "Start filtering to check access. If macOS asks, allow Sukut to record system audio."))
                        .foregroundStyle(Color.detail)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if step != 2 || !audio.phase.active {
                Button(L("Setup", "Skip Setup"), action: skip).disabled(audio.phase.busy)
            }
            Spacer()
            if step > 0 {
                Button(L("Setup", "Back")) { step -= 1 }.disabled(audio.phase.busy)
            }
            if audio.phase == .starting {
                Button(audio.powerTitle, action: audio.stop).buttonStyle(KeyButtonStyle(.borderedProminent))
            } else if audio.canStop {
                Button(audio.powerTitle, action: audio.stop)
            } else if step == 2 && audio.phase == .sourceMissing {
                Button(L("Audio", "Choose Source")) { choosingSource = true }
                    .buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction)
                    .popover(isPresented: $choosingSource) { RoutePicker(kind: .source) }
            } else if step == 2 {
                Button(audio.powerTitle, action: audio.start)
                    .buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction).disabled(audio.phase == .stopping)
            }
            if step < 2 && !audio.phase.busy {
                Button(L("Setup", "Continue")) { step += 1 }
                    .buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction).disabled(audio.phase.busy)
            } else if audio.phase.active {
                Button(L("Core", "Done")) { finish() }.buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func close() {
        if tour { tour = false } else { skip() }
    }

    private func skip() {
        guard !audio.phase.busy else { return }
        if step == 2, audio.phase.active { finish(); return }
        SetupHistory.finish()
        navigation.setup = false
    }

    private func finish() {
        SetupHistory.finish()
        navigation.setup = false
        navigation.page = .audio
    }
}

struct UpgradeWelcome: View {
    @Environment(Navigation.self) private var navigation
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Setup", "Welcome to Sukut %@", isolated(SetupHistory.version))).font(.title.bold()).accessibilityAddTraits(.isHeader)
            WaveHero()
            Text(L("Setup", "Now for your own videos and recordings, too.")).font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("Setup", "Open Filter a File, add one file or many, and choose a mode for each. Your settings are saved."))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Setup", "Continue")) { navigation.upgrade = false }.buttonStyle(KeyButtonStyle(.borderedProminent)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 478)
            .buttonStyle(KeyButtonStyle(.automatic))
            .onAppear {
                UserDefaults.standard.set(SetupHistory.version, forKey: "welcomeVersion")
            }
            .onExitCommand { navigation.upgrade = false }
    }
}
