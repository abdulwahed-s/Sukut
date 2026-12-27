import SwiftUI

struct SukutCommands: Commands {
    let app: AppDelegate

    var body: some Commands {
        let navigation = app.navigation
        let audio = app.audio
        let sheet = navigation.setup || navigation.upgrade || navigation.performance ||
            navigation.audioHelp || audio.asksForCode
        CommandGroup(replacing: .appSettings) {
            Button(L("Core", "Settings…")) { navigation.show(.settings) }.keyboardShortcut(",").disabled(sheet)
        }
        // Keep AppKit’s responder-chain Edit, Services, Hide, Window, Help
        // search and termination commands intact.
        CommandMenu(Page.audio.title) {
            Button(audio.powerTitle, action: audio.toggle)
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(audio.phase == .stopping)
            Divider()
            ForEach(AudioMode.allCases) { mode in
                Toggle(mode.title, isOn: Binding(get: { audio.mode == mode }, set: { _ in audio.select(mode) }))
            }
            Divider()
            ForEach([RouteKind.source, .output]) { kind in
                Menu(kind.title) {
                    QuickMenuItems(choices: audio.routeChoices(kind))
                }.disabled(audio.phase.busy)
            }
            Button(L("Audio", "Engine Performance") + "…") {
                navigation.show(.audio)
                navigation.performance = true
            }.disabled(sheet || audio.phase.busy)
        }
        CommandGroup(after: .sidebar) {
            Divider()
            page(.audio, "1")
            page(.files, "2")
            page(.phone, "3")
            page(.appearance, "4")
        }
        CommandGroup(before: .windowList) {
            Button(L("MenuBar", "Open Sukut")) { navigation.show() }
        }
        CommandGroup(replacing: .help) {
            Button(L("Help", "Sukut Help")) { navigation.show(.help) }.keyboardShortcut("?").disabled(sheet)
            Button(L("Settings", "Show Setup Guide")) {
                navigation.show()
                navigation.setup = true
            }.disabled(sheet)
            Button(Page.news.title) { navigation.show(.news) }.disabled(sheet)
            Button(L("Help", "Contact Support")) { Support.write() }
        }
    }

    private func page(_ page: Page, _ key: KeyEquivalent) -> some View {
        let navigation = app.navigation
        return Toggle(page.title, isOn: Binding(get: { navigation.page == page }, set: { _ in navigation.show(page) }))
            .keyboardShortcut(key)
            .disabled(navigation.setup || navigation.upgrade || navigation.performance || navigation.audioHelp || app.audio.asksForCode)
    }
}
