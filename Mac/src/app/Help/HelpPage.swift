import SwiftUI

enum Support {
    static let address = "altarafiyah@gmail.com"

    /// Opens a new message in the person's mail app. Nothing is filled in or sent for them.
    static func write() {
        if let url = URL(string: "mailto:" + address) { NSWorkspace.shared.open(url) }
    }
}

private struct HelpTopic: Identifiable {
    enum Action {
        case audio, source, output, privacy, performance, files, phone, video, setup, modes

        var label: String {
            switch self {
            case .audio: L("Help", "Open Audio")
            case .source: L("Audio", "Choose Source")
            case .output: L("Audio", "Choose Output")
            case .privacy: L("Audio", "Open System Settings")
            case .performance: L("Audio", "Engine Performance")
            case .files: Page.files.title
            case .phone: L("Help", "Open Phone")
            case .video: L("Video", "Open Video…")
            case .setup: L("Settings", "Show Setup Guide")
            case .modes: L("Audio", "Audio Help")
            }
        }
    }

    let symbol: String
    let title: String
    let detail: String
    let action: Action
    var id: String { symbol }

    init(_ symbol: String, _ title: String, _ detail: String, _ action: Action) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.action = action
    }

    static let playback = [
        HelpTopic("speaker.slash", L("Help", "No sound"),
                  L("Help", "Stop filtering and play something with speech. Check that the app is playing through the expected speakers or headphones. If you only lose sound with Sukut on, check the output and system audio recording permission."), .output),
        HelpTopic("speaker.wave.2", L("Help", "I hear sound twice"),
                  L("Help", "Stop filtering. Pause duplicate tabs or players, and close any app that monitors the same audio. If you opened a video in Sukut, pause the original player. Start filtering again with one source."), .audio),
        HelpTopic("lock.shield", L("Help", "System audio recording permission"),
                  L("Help", "In System Settings, open Privacy & Security, then Screen & System Audio Recording. Allow Sukut to record system audio. Reopen it if macOS asks, play sound and start filtering. Sukut doesn’t need your microphone."), .privacy),
        HelpTopic("macwindow", L("Help", "Filter one app only"),
                  L("Help", "Play sound in the app, then select it under Audio Source. If a browser has several streams, choose the one you want to filter. Other streams and apps keep their original sound. After reopening Sukut, choose the source again."), .source),
        HelpTopic("questionmark.folder", L("Help", "Protected audio or a missing source"),
                  L("Help", "Sukut can’t filter protected content or audio macOS doesn’t share. If an app is missing, start playback and refresh the source list. If it still doesn’t appear, stop filtering to hear the original sound."), .source),
        HelpTopic("headphones", L("Help", "Bluetooth headphones"),
                  L("Help", "Connect the headphones to your Mac, then choose them as the output in Sukut. If they disconnect, check the output before you resume. Bluetooth can add delay. Try a wired output for video."), .output)
    ]

    static let performance = [
        HelpTopic("clock", L("Help", "Audio delay and video sync"),
                  L("Help", "Live filtering takes time, so sound may lag behind the picture. Turn off Smart Mode and try Lowest buffering. If audio breaks up, return to Balanced. For a file on your Mac, open it directly in Sukut."), .performance),
        HelpTopic("brain", L("Help", "Gaps, buffering and Smart Mode"),
                  L("Help", "Smart Mode measures your Mac’s speed and adjusts as the load changes. For gaps in manual mode, try High or Maximum buffering before CPU Saving. Saving CPU can let more music through. Changing buffering briefly restarts playback."), .performance),
        HelpTopic("moon.zzz", L("Help", "Standby during silence"),
                  L("Help", "When the source is completely silent, the engine rests and resumes automatically when sound returns. If Sukut reports no sound while speech is playing, check the selected app and permission."), .audio)
    ]

    static let more = [
        HelpTopic("film.stack", L("Help", "Filter your own videos and recordings"), [
            L("Help", "Open Filter a File, then drop videos or recordings there or choose them. You can also open several files at once from Finder."),
            L("Help", "Choose a mode for each file. You can make the sound up to 20 dB louder and trim the start and the end. Compare the original with the filtered sound, then save a video or the sound only."),
            L("Help", "Click Filter and Save. Sukut makes a new file, such as “Lecture – Sukut”, and leaves the original as it is. Everything stays on this Mac."),
            L("Help", "Sukut can’t open copy-protected files or files in WebM or MKV format."),
        ].joined(separator: "\n\n"), .files),
        HelpTopic("play.rectangle", L("Help", "Open a video or save a filtered copy"),
                  L("Help", "Choose Open Video or drop your own file on the window. Check the filter switch in the player. Turning it off plays the original sound. Choose Save Filtered Copy to create a separate file."), .video),
        HelpTopic("iphone", L("Help", "Set up an Android phone by USB"),
                  L("Help", "Unlock the phone, turn on USB debugging in Developer options and connect a USB data cable. Allow this Mac on the phone. Select the phone in Sukut and follow the setup steps. After activation, start playback on the phone."), .phone),
        HelpTopic("slider.horizontal.3", L("Help", "Music Filter, Custom Mix and Strict"),
                  L("Help", "Music Filter keeps speech and other sounds. Custom Mix adjusts the background. Strict keeps speech and can remove some effects. Choosing a mode alone won’t start filtering."), .modes),
        HelpTopic("book", L("Help", "Set up Sukut again"),
                  L("Help", "Repeat the setup guide to review permissions, choose a mode and learn how to start filtering."), .setup)
    ]
}

struct HelpPage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(Navigation.self) private var navigation
    @Environment(VideoModel.self) private var video
    @Environment(Preferences.self) private var preferences
    @Environment(AudioModel.self) private var audio
    @State private var query = ""
    @State private var expanded: Set<String> = []
    @State private var modes = false
    @State private var performance = false
    @State private var shortcuts = false

    private let keys = [
        (Page.audio.title, "⌘1"), (Page.files.title, "⌘2"), (Page.phone.title, "⌘3"), (Page.appearance.title, "⌘4"),
        (L("Audio", "Start Filtering") + " / " + L("Audio", "Stop Filtering"), "⇧⌘F"),
        (L("Video", "Save Filtered Copy…"), "⌘S"),
        (L("Video", "Open Video…"), "⌘O"), (L("Files", "Filter Files…"), "⇧⌘O"), (Page.settings.title, "⌘,"),
        (L("Help", "Sukut Help"), "⌘?"), (L("Help", "Close Window"), "⌘W"),
        (L("Help", "Hide Sukut"), "⌘H"), (L("Help", "Quit Sukut"), "⌘Q")
    ]
    private var terms: [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }
    private var groups: [(String, [HelpTopic])] {
        [(L("Audio", "Playback"), HelpTopic.playback),
         (L("Audio", "Engine Performance"), HelpTopic.performance),
         (L("Help", "Using Sukut"), HelpTopic.more)]
    }
    private var results: [(String, [HelpTopic])] {
        groups.compactMap { title, topics in
            let matches = topics.filter { topic in
                let text = [title, topic.title, topic.detail, topic.action.label].joined(separator: " ")
                return terms.allSatisfy { text.localizedStandardContains($0) }
            }
            return matches.isEmpty ? nil : (title, matches)
        }
    }
    private var showKeys: Bool {
        let captions = keys.map { $0.0 + " " + $0.1 }.joined(separator: " ")
        let text = L("Help", "Keyboard Shortcuts") + " " + captions
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }

    var body: some View {
        let matches = results
        PageColumn {
            if matches.isEmpty && !showKeys {
                ContentUnavailableView {
                    Label(L("Help", "No matching topics"), systemImage: "magnifyingglass")
                } description: {
                    Text(L("Help", "Try a shorter search, such as “sound” or “USB”."))
                } actions: {
                    Button(L("Help", "Clear Search")) { query = "" }
                }
            }
            ForEach(matches, id: \.0) { title, topics in
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Card(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(topics) { topic in
                            if topic.id != topics.first?.id { Divider().padding(.leading, 16) }
                            TopicDisclosure(topic: topic, expanded: disclosure(topic), action: perform)
                        }
                    }
                }
            }
            if showKeys {
                Card {
                    DisclosureGroup(isExpanded: $shortcuts) {
                        Grid(horizontalSpacing: 16, verticalSpacing: preferences.compact ? 6 : 10) {
                            ForEach(keys, id: \.1) { name, combination in
                                GridRow {
                                    Text(name).frame(maxWidth: .infinity, alignment: .leading)
                                    Text(isolated(combination)).monospaced().fontWeight(.medium)
                                }.accessibilityElement(children: .combine)
                            }
                        }.padding(.top, 12)
                    } label: {
                        Label(L("Help", "Keyboard Shortcuts"), systemImage: "keyboard").font(.headline)
                            .keyboardControl { shortcuts.toggle() }.environment(\.keyboardInside, 9)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L("Help", "Contact Support"), systemImage: "envelope").font(.headline)
                    Text(L("Help", "Didn’t find an answer? Write to us and say what you played and what you heard."))
                        .foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                    Text(isolated(Support.address)).textSelection(.enabled)
                    Button(L("Help", "Write an Email"), action: Support.write)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: L("Help", "Search Help"))
        .onChange(of: scheme) {
            // SwiftUI gives the search text a fixed color for the theme it was typed in.
            for case let item as NSSearchToolbarItem in navigation.window?.toolbar?.items ?? [] {
                let field = item.searchField
                field.textColor = .controlTextColor
                if let editor = field.currentEditor() as? NSTextView {
                    editor.textColor = .controlTextColor
                } else {
                    field.stringValue = field.stringValue // drops the old attributes
                }
            }
        }
        .onChange(of: query) {
            expanded = terms.isEmpty ? [] : Set(results.flatMap { $0.1.map(\.id) })
            shortcuts = !terms.isEmpty && showKeys
        }
        .sheet(isPresented: $modes) { AudioHelp() }
        .sheet(isPresented: $performance) { PerformanceSheet(settings: audio.performance) }
        #if SUKUT_PREVIEW
        .onAppear { query = UserDefaults.standard.string(forKey: "previewSearch") ?? "" }
        #endif
    }

    private func disclosure(_ topic: HelpTopic) -> Binding<Bool> {
        Binding(get: { expanded.contains(topic.id) }, set: { open in
            if open { expanded.insert(topic.id) } else { expanded.remove(topic.id) }
        })
    }

    private func perform(_ action: HelpTopic.Action) {
        switch action {
        case .audio: navigation.show(.audio)
        case .files: navigation.show(.files)
        case .phone: navigation.show(.phone)
        case .privacy: AudioPrivacy.openSettings()
        case .video: video.choose()
        case .performance: performance = true
        case .modes: modes = true
        case .setup: navigation.setup = true
        case .source, .output: break // Presented at the topic’s button.
        }
    }
}

private struct TopicDisclosure: View {
    @Environment(Preferences.self) private var preferences
    @Environment(AudioModel.self) private var audio
    @State private var route: RouteKind?
    let topic: HelpTopic
    @Binding var expanded: Bool
    let action: (HelpTopic.Action) -> Void

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(topic.detail).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                Button(topic.action.label) {
                    switch topic.action {
                    case .source: route = .source
                    case .output: route = .output
                    default: action(topic.action)
                    }
                }
                .disabled(audio.phase.busy && (topic.action == .source || topic.action == .output))
                .popover(item: $route) { kind in RoutePicker(kind: kind) }
            }.padding(.top, 10).padding(.bottom, 4)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: topic.symbol).frame(width: 20).foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(topic.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: preferences.compact ? 26 : 32)
            .contentShape(Rectangle())
            .keyboardControl { expanded.toggle() }.environment(\.keyboardInside, 9)
        }
        .padding(.vertical, preferences.compact ? 3 : 5).padding(.horizontal, preferences.compact ? 12 : 16)
    }
}
