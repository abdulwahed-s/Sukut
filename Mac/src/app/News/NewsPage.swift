import SwiftUI

private enum AboutSukut {
    static let version = SetupHistory.version
    static let author = L("News", "Developed by الطرفية")
    static let privacy = L("News", "Audio is processed on this Mac. Sukut saves a filtered copy only when you ask.")
    static let credits = L("News", "Audio processing uses TensorFlow Lite and KissFFT. See Licenses for all contributors and notices.")

    @MainActor static func show() {
        let text = NSMutableAttributedString(string: [author, credits, privacy].joined(separator: "\n\n"))
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.baseWritingDirection = isArabic ? .rightToLeft : .leftToRight
        text.addAttributes([.font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                            .foregroundColor: NSColor.labelColor, .paragraphStyle: style],
                           range: NSRange(location: 0, length: text.length))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: L("Core", "Sukut"), .applicationVersion: version, .version: "", .credits: text
        ])
    }
}

struct NewsPage: View {
    @Environment(Preferences.self) private var preferences
    @Environment(Navigation.self) private var navigation
    @Environment(\.colorScheme) private var scheme
    @State private var licenses = false

    var body: some View {
        #if SUKUT_PREVIEW
        if UserDefaults.standard.bool(forKey: "previewLicenses") {
            LicenseReader().padding(20).frame(maxWidth: 530, maxHeight: 370)
        } else { release }
        #else
        release
        #endif
    }

    private var release: some View {
        PageColumn {
            WaveHero()
            HStack {
                Text(L("News", "Sukut %@", isolated(AboutSukut.version))).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(L("Help", "Sukut Help")) { navigation.show(.help) }.buttonStyle(KeyLinkStyle())
            }
            Card {
                VStack(alignment: .leading, spacing: preferences.compact ? 10 : 14) {
                    change("film.stack", .musicFilter, L("News", "Filter your own videos and recordings"),
                           L("News", "Add several files at once. Choose a mode, adjust amplification and trim each file separately. Sukut saves new copies and leaves the originals unchanged."))
                    Divider()
                    change("menubar.rectangle", .strict, L("News", "A clearer س in the menu bar"),
                           L("News", "Look for the same س you see in Android Quick Settings. Click it to change modes or stop filtering."))
                    Divider()
                    change("iphone", .customMix, L("News", "Sukut for Android %@", isolated(PhoneModel.bundledVersion)),
                           L("News", "Setup previews each mode and stays open while your computer activates Sukut. You can also share a video with Sukut to filter its sound."))
                }
            }
            Text(L("News", "Also in %@", isolated("0.6"))).font(.headline).accessibilityAddTraits(.isHeader)
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L("Audio", "Smart Mode"), systemImage: "brain")
                    Label(L("News", "Custom Mix and amplification"), systemImage: "slider.horizontal.3")
                    Label(L("News", "Videos on your Mac"), systemImage: "play.rectangle")
                    Label(L("News", "Android phone setup"), systemImage: "iphone")
                    Label(L("News", "Dock icon and layout"), systemImage: "paintpalette")
                }
            }
            Text(L("News", "About Sukut")).font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 4)
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("News", "Version %@", isolated(AboutSukut.version)) + " · " + AboutSukut.author).fontWeight(.medium)
                    Text(AboutSukut.credits).foregroundStyle(Color.detail)
                    Label(AboutSukut.privacy, systemImage: "lock").foregroundStyle(Color.detail)
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { aboutButtons }.fixedSize()
                        VStack(alignment: .leading, spacing: 8) { aboutButtons }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $licenses) { LicenseReader().padding(20).frame(width: 530, height: 370) }
    }

    @ViewBuilder private var aboutButtons: some View {
        Button(L("News", "About Sukut"), action: AboutSukut.show)
        Button(L("News", "Licenses…")) { licenses = true }
    }

    private func change(_ symbol: String, _ mode: AudioMode, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: preferences.compact ? 16 : 19, weight: .medium))
                .frame(width: 26, height: 24).foregroundStyle(mode.color(scheme)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }
}

private struct LicenseFile: Identifiable {
    let id: URL
    let label: String

    static func bundled() -> [LicenseFile] {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("licenses"),
              let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                         options: [.skipsHiddenFiles]) else { return [] }
        var items = [LicenseFile]()
        for case let url as URL in files {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let component = url.deletingLastPathComponent().lastPathComponent
            items.append(LicenseFile(id: url, label: component + " · " + url.lastPathComponent))
        }
        return items.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}

private struct LicenseReader: View {
    @Environment(\.dismiss) private var dismiss
    @State private var files = LicenseFile.bundled()
    @State private var index = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("News", "Open Source Licenses")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if files.indices.contains(index) {
                Picker(L("News", "Component"), selection: $index) {
                    ForEach(files.indices, id: \.self) { i in Text(isolated(files[i].label)).tag(i) }
                }.frame(maxWidth: .infinity)
                    .accessibilityLabel(L("News", "Component"))
                    .selectionKeys($index, in: Array(files.indices))
                let file = files[index]
                if let text = try? String(contentsOf: file.id, encoding: .utf8) {
                    ScrollView {
                        Text(verbatim: text).textSelection(.enabled).font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                    .focusable(true, interactions: .edit)
                    .environment(\.layoutDirection, .leftToRight)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .id(file.id)
                } else { unavailable }
            } else { unavailable }
            HStack { Spacer(); Button(L("Core", "Done")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }.onExitCommand { dismiss() }
    }

    private var unavailable: some View {
        Text(L("News", "The license text could not be read.")).frame(maxHeight: .infinity)
    }
}
