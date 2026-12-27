import SwiftUI

struct FilesPage: View {
    @Environment(FileModel.self) private var files
    @Environment(Preferences.self) private var preferences
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @State private var targeted = false

    var body: some View {
        GeometryReader { page in
            let wide = page.size.width >= 760
            let compact = preferences.compact || page.size.height < 590
            let margin: CGFloat = compact || page.size.width < 570 ? 16 : Theme.margin
            let gap: CGFloat = compact ? 10 : Theme.gap
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: gap) {
                        if !files.problem.isEmpty {
                            Label(files.problem, systemImage: "exclamationmark.triangle")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if files.items.isEmpty {
                            FileWelcome(narrow: page.size.width < 660, compact: compact)
                        } else if let item = files.current {
                            let player = FilePlayer(item: item, compact: compact,
                                                    height: min(420, page.size.height * (wide ? 0.48 : 0.36)))
                            let options = FileOptions(item: item, compact: compact)
                            if wide {
                                HStack(alignment: .top, spacing: gap) {
                                    VStack(spacing: gap) {
                                        player
                                        FileList(compact: compact)
                                    }
                                    options.frame(width: min(380, max(286, page.size.width * 0.34)))
                                }
                            } else {
                                player
                                options
                                FileList(compact: compact)
                            }
                        } else {
                            FileList(compact: compact)
                        }
                    }
                    .frame(maxWidth: files.items.isEmpty ? 840 : 1200, alignment: .leading)
                    .padding(margin)
                    .frame(maxWidth: .infinity)
                }
                if let item = files.current {
                    Divider()
                    FileActions(item: item, narrow: page.size.width < 580)
                        .frame(maxWidth: 1200)
                        .padding(.horizontal, margin)
                        .padding(.vertical, compact ? 10 : 15)
                }
            }
        }
        .transaction {
            if !preferences.animations || reduceMotion { $0.disablesAnimations = true; $0.animation = nil }
        }
        .contentShape(Rectangle())
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: Theme.radius)
                    .fill(.regularMaterial).strokeBorder(Color.accentColor, lineWidth: 3)
                    .overlay { Label(L("Files", "Drop to add"), systemImage: "plus.circle").font(.title2.bold()) }
                    .padding(8).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in files.add(urls) } isTargeted: { targeted = $0 }
        .onAppear {
            files.appear()
            files.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in files.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in files.refresh() }
        .onDisappear(perform: files.pause)
    }
}

private struct FileWelcome: View {
    @Environment(FileModel.self) private var files
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    let narrow: Bool
    let compact: Bool

    var body: some View {
        let tint = AudioMode.musicFilter.color(scheme)
        VStack(spacing: compact ? 10 : 16) {
            HStack(spacing: 12) {
                badge("film", tint: tint)
                badge("music.note", tint: AudioMode.customMix.color(scheme))
            }.accessibilityHidden(true)
            Text(L("Files", "Drop videos or recordings here"))
                .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Button(action: files.chooseFiles) {
                Label(L("Files", "Choose Files…"), systemImage: "plus")
            }.buttonStyle(KeyButtonStyle(.borderedProminent)).controlSize(.large)
            Text(L("Files", "MP4, MOV, M4A, MP3, WAV and more"))
                .font(.callout).foregroundStyle(Color.detail)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 22 : 42)
        .padding(.horizontal, 12)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.radius)
            shape.fill(tint.opacity(0.04))
            shape.strokeBorder(contrast == .increased ? Color.primary : tint.opacity(0.65),
                               style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
        }
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            fact("list.bullet", L("Files", "One file or many"), L("Files", "Add them to a list and filter them in one go."))
            fact("headphones", L("Files", "Listen first"), L("Files", "Compare the original with the filtered sound."))
            fact("checkmark.shield", L("Files", "Your originals are safe"), L("Files", "Sukut works on this Mac and saves separate copies."))
        }
    }

    private func badge(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: compact ? 21 : 26, weight: .medium))
            .foregroundStyle(tint).frame(width: compact ? 44 : 56, height: compact ? 44 : 56)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Card(padding: compact ? 11 : 16) {
            let layout = narrow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            layout {
                Image(systemName: symbol).font(.title2).frame(width: 23, height: 22)
                    .foregroundStyle(AudioMode.musicFilter.color(scheme))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(Color.detail)
                        .lineLimit((narrow ? 1 : 2)...).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.accessibilityElement(children: .combine)
    }
}
