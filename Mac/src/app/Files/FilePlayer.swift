import AVFoundation
import SwiftUI

/// `exact` adds the tenth of a second when there is one: "0:10.8".
func fileTime(_ seconds: Double, exact: Bool = false) -> String {
    let tenths = max(0, Int((seconds * 10).rounded())), n = exact ? tenths / 10 : max(0, Int(seconds))
    let part = exact && tenths % 10 > 0 ? ".\(tenths % 10)" : ""
    return (n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
                      : String(format: "%d:%02d", n / 60, n % 60)) + part
}

struct FilePlayer: View {
    @Environment(FileModel.self) private var files
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @State private var trimOpen: Bool?
    let item: FileItem
    let compact: Bool
    let height: CGFloat

    private var trimming: Bool { trimOpen ?? !item.whole }
    private var original: Bool { files.original || files.soundState == .off }

    var body: some View {
        Card(padding: compact ? 12 : 14) {
            VStack(spacing: compact ? 9 : 12) {
                stage
                if item.known {
                    transport.disabled(!files.ready)
                    HStack(spacing: 12) {
                        if files.soundState == .failed {
                            Label(L("Video", "Sukut can't filter this sound, so it stays muted."), systemImage: "speaker.slash")
                                .fixedSize(horizontal: false, vertical: true)
                                .onAppear { announce(L("Video", "Sukut can't filter this sound, so it stays muted.")) }
                        } else {
                            let compare = Binding(get: { original }, set: files.hear)
                            Picker(L("Audio", "Playback"), selection: compare) {
                                Text(L("Files", "Original")).tag(true)
                                Text(L("Files", "Filtered")).tag(false)
                            }
                            .labelsHidden().pickerStyle(.segmented)
                            .selectionKeys(compare, in: [true, false]).disabled(!files.ready)
                        }
                        if item.canTrim {
                            Button { trimOpen = !trimming } label: {
                                Label(L("Files", "Trim"), systemImage: trimming ? "checkmark" : "scissors")
                            }
                            .fixedSize().disabled(item.busy || !files.ready)
                            .accessibilityAddTraits(trimming ? .isSelected : [])
                        }
                    }
                    if item.canTrim && trimming {
                        trimControls.disabled(item.busy || !files.ready)
                        if item.savesVideo {
                            Text(L("Files", "The start moves to the nearest earlier point where the picture can be cut."))
                                .font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .onChange(of: item.id) { trimOpen = nil }
    }

    private var stage: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: height)
            .overlay { picture }
            .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var picture: some View {
        ZStack {
            if files.opening {
                if let image = item.picture {
                    Image(nsImage: image).resizable().scaledToFit().opacity(0.45).accessibilityHidden(true)
                }
                ProgressView().accessibilityLabel(L("Files", "Reading…"))
            } else if item.hasPicture {
                FilePicture(player: files.player).accessibilityHidden(true)
            } else {
                artwork
            }
        }
    }

    private var artwork: some View {
        let filtered = !original && files.soundState != .failed
        let motion = files.playing && preferences.animations && !reduceMotion
        let settings = WaveSettings(file: item.choice, scheme: scheme, contrast: contrast, motion: motion && filtered)
        let d: CGFloat = compact ? 60 : 82
        return ZStack {
            WaveView(settings: settings).frame(height: d * 1.45).opacity(filtered ? 1 : 0.36)
            if filtered {
                Circle().fill(item.choice.mode.color(scheme, power: true)).frame(width: d, height: d)
                Pillars(settings: settings).frame(width: d / 2, height: d / 2)
            } else { SeenMark(size: d) }
        }.accessibilityHidden(true)
    }

    private var transport: some View {
        let title = files.playing ? L("Files", "Pause") : L("Files", "Play")
        return HStack(spacing: 10) {
            Button(action: files.togglePlay) {
                Image(systemName: files.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16)).frame(width: 34, height: 34)
                    .foregroundStyle(Color(nsColor: KeyLinkStyle.color)).background(Color.accentColor.opacity(0.12), in: Circle())
            }
            .buttonStyle(QuietButtonStyle(circular: true)).help(title).accessibilityLabel(title)
            .keyboardShortcut(KeyboardUse.shared.active ? nil : KeyboardShortcut(.space, modifiers: []))
            HStack(spacing: 9) {
                Text(isolated(fileTime(files.position))).accessibilityHidden(true)
                timeSlider(L("Files", "Position"), files.position, item.start...item.end, set: files.seek)
                Text(isolated(fileTime(item.end))).accessibilityHidden(true)
            }.environment(\.layoutDirection, .leftToRight)
                .font(.callout.monospacedDigit()).foregroundStyle(Color.detail)
        }
    }

    private var trimControls: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text(L("Files", "Start")).gridColumnAlignment(.leading).accessibilityHidden(true)
                timeSlider(L("Files", "Start"), item.start, 0...floor(item.length), whole: true, step: files.stepStart) { seconds in
                    files.trim(start: min(seconds, floor(item.end) - 1), end: item.end)
                }
                Text(isolated(fileTime(item.start, exact: true))).accessibilityHidden(true)
            }
            GridRow {
                Text(L("Files", "End")).accessibilityHidden(true)
                timeSlider(L("Files", "End"), item.end, 0...item.length, whole: true) { seconds in
                    files.trim(start: item.start, end: max(seconds, item.start + 1))
                }
                Text(isolated(fileTime(item.end, exact: true))).accessibilityHidden(true)
            }
        }.font(.callout.monospacedDigit())
    }

    private func timeSlider(_ title: String, _ value: Double, _ range: ClosedRange<Double>,
                            whole: Bool = false, step: ((Bool) -> Void)? = nil, set: @escaping (Double) -> Void) -> some View {
        func move(forward: Bool) {
            if let step { step(forward); return }
            // Whole seconds, and the very end, which is seldom one.
            let next = whole ? (forward ? floor(value) + 1 : ceil(value) - 1) : value + (forward ? 5 : -5)
            set(min(range.upperBound, max(range.lowerBound, next)))
        }
        func near(_ place: Double) -> Double {
            place > range.upperBound - 0.25 ? range.upperBound : min(range.upperBound, place.rounded())
        }
        return Slider(value: Binding(get: { value }, set: { set(whole ? near($0) : $0) }), in: range) {
            Text(title)
        }
        .labelsHidden().accessibilityValue(isolated(fileTime(value, exact: whole)))
        .accessibilityAdjustableAction { move(forward: $0 == .increment) }
        .keyboardControl()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
            guard !KeyboardUse.shared.revealingFocus else { return .handled }
            move(forward: key.key == .rightArrow || key.key == .upArrow)
            return .handled
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct FilePicture: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let layer = view.layer as? AVPlayerLayer, layer.player !== player { layer.player = player }
    }
}

private extension WaveSettings {
    init(file: FileChoice, scheme: ColorScheme, contrast: ColorSchemeContrast, motion: Bool) {
        mode = file.mode
        phase = .on
        dark = scheme == .dark
        self.contrast = contrast == .increased
        self.motion = motion
        func unit(_ db: Int) -> Double { db <= -21 ? 0 : Double(db + 21) / 31 }
        switch mode {
        case .musicFilter: levels = [1, 0.83, 0.68]
        case .strict: levels = [0.46, 0.34, 0.38]
        case .customMix:
            levels = file.advanced ? [unit(file.voice), unit(file.music), unit(file.ambience)]
                                   : [0.7, 0.4, unit(file.background)]
        }
    }
}
