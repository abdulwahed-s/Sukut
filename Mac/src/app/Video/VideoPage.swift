import SwiftUI
import AVKit

struct VideoPage: View {
    let model: VideoModel
    @Environment(AudioModel.self) private var audio
    @Environment(Preferences.self) private var preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sukutContrast) private var contrast
    @Environment(\.sukutReduceMotion) private var reduceMotion
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            if !model.pendingFiles.isEmpty {
                Menu(L("Video", "Other Files (%d)", model.pendingFiles.count)) {
                    ForEach(model.pendingFiles, id: \.self) { file in
                        Button(file.lastPathComponent) { model.open(file) }
                    }
                }.fixedSize().disabled(model.saving || model.opening).padding(6)
            }
            if model.loaded {
                if model.audioOnly {
                    artwork
                    NativePlayer(player: model.player, audioOnly: true).frame(maxWidth: 720).frame(height: 48)
                        .clipShape(Capsule()).padding(.horizontal, 10).padding(.bottom, 8)
                        .accessibilityElement(children: .contain).accessibilityLabel(L("Video", "Audio player"))
                } else {
                    NativePlayer(player: model.player, audioOnly: false).background(.black)
                        .accessibilityElement(children: .contain).accessibilityLabel(L("Video", "Video player"))
                }
                Divider()
                controls
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowReader { _ in })
        .contentShape(Rectangle())
        .overlay {
            if targeted && !model.saving {
                RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            !model.saving && model.openFiles(urls)
        } isTargeted: { targeted = $0 }
    }

    private var artwork: some View {
        let preparing = model.opening || model.state == .waiting
        let playing = model.state == .filtering
        let settings = WaveSettings(audio: audio, scheme: scheme, contrast: contrast,
                                    motion: (playing || preparing) && !reduceMotion && preferences.animations,
                                    phase: preparing ? .starting : .on)
        let diameter: CGFloat = preferences.compact ? 68 : 84
        return ZStack {
            WaveView(settings: settings)
                .frame(height: diameter * 1.45)
                .opacity(model.state == .off || model.state == .failed ? 0.36 : 1)
            if model.enabled || model.opening {
                Circle().fill(audio.mode.color(scheme, power: true)).frame(width: diameter, height: diameter)
                Pillars(settings: settings).frame(width: diameter * 0.5, height: diameter * 0.5)
            } else {
                SeenMark(size: diameter)
            }
        }
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            artwork.frame(height: 132)
            if model.opening {
                Text(L("Video", "Preparing the sound…")).font(.title2.weight(.semibold))
                    .task {
                        // Fast loads can go straight to the result.
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled && model.opening { announce(L("Video", "Preparing the sound…")) }
                    }
                Button(L("Core", "Cancel"), action: model.close).keyboardShortcut(.cancelAction).padding(.top, 16)
            } else {
                Text(model.problem == nil ? L("Video", "Drop a video or sound file here") : L("Video", "Can’t open this file"))
                    .font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(model.problem ?? L("Video", "Filter the sound on this Mac. Save a copy whenever you like."))
                    .font(.body).foregroundStyle(Color.detail).frame(maxWidth: 420).padding(.top, 7)
                Button(action: model.choose) {
                    Label(L("Video", "Open Video…"), systemImage: "folder")
                }.controlSize(.large).keyboardShortcut(.defaultAction).padding(.top, 22)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 18) {
                HStack(spacing: 10) {
                    Toggle(L("Video", "Filter Audio"), isOn: Binding(get: { model.enabled }, set: model.filter))
                        .labelsHidden().toggleStyle(KeySwitchStyle()).accessibilityValue(model.status)
                        .help(L("Video", "Filter playback in this window only."))
                        .disabled(!model.hasSound || model.state == .failed)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Video", "Filter Audio")).font(.headline)
                        Text(model.status).font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityHidden(true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                let explanation = L("Video", "Shared with Audio")
                VStack(spacing: 3) {
                    Picker(L("Audio", "Audio Mode"), selection: Binding(get: { audio.mode }, set: audio.select)) {
                        ForEach(AudioMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol)
                                .foregroundStyle(model.hasSound && model.state != .failed ? mode.color(scheme, power: true) : .secondary)
                                .tag(mode)
                        }
                    }
                    .labelsHidden().frame(width: 154)
                    .selectionKeys(Binding(get: { audio.mode }, set: audio.select), in: AudioMode.allCases)
                    .help(L("Video", "Changing this mode also changes the mode on the Audio page."))
                    .accessibilityHint(explanation)
                    Text(explanation).font(.caption).foregroundStyle(Color.detail).accessibilityHidden(true)
                }.disabled(!model.hasSound || model.state == .failed)
                Button(L("Video", "Save Filtered Copy…"), action: model.save)
                    .fixedSize().disabled(!model.canSave)
            }
            if model.saving || model.saved != nil || model.exportMessage != nil {
                Divider()
                exportStatus
            }
        }
        .padding(.horizontal, preferences.compact ? 14 : 20)
        .padding(.vertical, preferences.compact ? 10 : 14)
    }

    @ViewBuilder private var exportStatus: some View {
        if let progress = model.progress {
            Text(model.copyMix).font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                let title = model.cancelling ? L("Video", "Cancelling…") : L("Video", "Saving…")
                Text(title).accessibilityHidden(true)
                ProgressView(value: progress).accessibilityLabel(title)
                Text(progress, format: .percent).monospacedDigit().frame(minWidth: 40).accessibilityHidden(true)
                Button(L("Core", "Cancel"), action: model.cancelSave).disabled(model.cancelling)
            }
        } else {
            HStack(spacing: 12) {
                if let saved = model.saved {
                    Label(L("Video", "Filtered copy saved.") + " " + model.copyMix, systemImage: "checkmark.circle")
                    Spacer()
                    Button(L("Video", "Show in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([saved])
                    }
                } else if let message = model.exportMessage {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                Button(action: model.dismissResult) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(KeyButtonStyle(.plain)).foregroundStyle(.secondary)
                    .accessibilityLabel(L("Video", "Dismiss")).help(L("Video", "Dismiss"))
            }
        }
    }
}
