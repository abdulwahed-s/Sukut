import SwiftUI

struct FileOptions: View {
    @Environment(FileModel.self) private var files
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutDifferentiate) private var differentiate
    @FocusState private var modeFocus: AudioMode?
    @State private var applied: UUID?
    let item: FileItem
    let compact: Bool

    private func choice<Value>(_ key: WritableKeyPath<FileChoice, Value>) -> Binding<Value> {
        Binding(get: { item.choice[keyPath: key] }, set: { value in
            if files.current === item { files.choose { $0[keyPath: key] = value } }
        })
    }

    var body: some View {
        Card(padding: compact ? 12 : 16) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                Text(L("Files", "Mode")).font(.headline).accessibilityAddTraits(.isHeader)
                VStack(spacing: 5) {
                    ForEach(AudioMode.allCases) { mode in modeButton(mode) }
                }
                if item.choice.mode == .customMix { levels }
                Divider()
                HStack {
                    let title = L("Files", "Audio amplification")
                    Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                    Spacer(minLength: 4)
                    Toggle(title, isOn: choice(\.louder)).labelsHidden().toggleStyle(KeySwitchStyle())
                }
                if item.choice.louder {
                    LevelSlider(title: L("Files", "Level"), symbol: "speaker.wave.3", value: choice(\.boost),
                                range: 1...FileChoice.mostBoost, resetValue: 6)
                }
                if item.hasPicture {
                    Divider()
                    Text(L("Files", "Save as")).font(.headline).accessibilityHidden(true)
                    Picker(L("Files", "Save as"), selection: choice(\.audioOnly)) {
                        Text(L("Files", "Video")).tag(false)
                        Text(L("Files", "Sound only")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).selectionKeys(choice(\.audioOnly), in: [false, true])
                }
                if files.items.count > 1 {
                    Divider()
                    applyButton
                }
            }
        }
        .disabled(item.busy)
        .onChange(of: item.id) { applied = nil }
    }

    private func modeButton(_ mode: AudioMode) -> some View {
        let selected = item.choice.mode == mode
        let tint = mode.color(scheme)
        let shape = RoundedRectangle(cornerRadius: 10)
        return Button { files.choose { $0.mode = mode } } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(tint).frame(width: 22)
                Text(mode.title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(tint) }
            }
            .padding(.horizontal, 10).padding(.vertical, compact ? 6 : 9)
            .background(shape.fill(tint.opacity(selected ? 0.10 : 0)))
            .overlay {
                if selected {
                    shape.strokeBorder(differentiate || contrast == .increased ? Color.primary : tint, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(QuietButtonStyle())
        .opacity(item.busy && contrast != .increased ? 0.6 : 1)
        .choiceKeys(mode, in: AudioMode.allCases, focus: $modeFocus) { next in files.choose { $0.mode = next } }
        .accessibilityLabel(mode.title).accessibilityHint(mode.detail(advanced: item.choice.advanced))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var levels: some View {
        let tint = AudioMode.customMix.color(scheme)
        if item.choice.advanced {
            LevelSlider(title: L("Audio", "Voice"), symbol: "mic", value: choice(\.voice), range: -21...10, tint: .blue)
            LevelSlider(title: L("Audio", "Music"), symbol: "music.note", value: choice(\.music),
                        range: -21...10, tint: .purple, resetValue: -20)
            LevelSlider(title: L("Audio", "Background"), symbol: "wind", value: choice(\.ambience), range: -21...10, tint: tint)
        } else {
            LevelSlider(title: L("Files", "Background sounds"), symbol: "wind", value: choice(\.background),
                        range: -20...10, tint: tint)
        }
    }

    private var applyButton: some View {
        let hint = L("Files", "The other files get this mode, amplification and format")
        return Button {
            files.useForAll()
            applied = UUID()
        } label: {
            Label(L("Files", "Use for all files"), systemImage: applied == nil ? "square.on.square" : "checkmark")
                .frame(maxWidth: .infinity)
        }
        .help(hint).accessibilityHint(hint)
        .disabled(files.saving) // Files in line keep their choices.
        .task(id: applied) {
            guard applied != nil else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { applied = nil }
        }
    }
}
