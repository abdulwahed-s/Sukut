import SwiftUI

struct RoutePicker: View {
    @Environment(AudioModel.self) private var audio
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var showAll = false
    @FocusState private var searching: Bool
    @FocusState private var focused: String?
    let kind: RouteKind

    var body: some View {
        let routes = audio.routes(kind, all: true)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = audio.routes(kind)
        let results = term.isEmpty ? (showAll ? routes : primary) : routes.filter { $0.name.localizedStandardContains(term) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: audio.refresh) {
                    Label(L("Audio", "Refresh"), systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.disabled(audio.refreshing).help(L("Audio", "Refresh"))
            }
            TextField(kind == .source ? L("Audio", "Search Apps") : L("Audio", "Search Devices"), text: $query)
                .textFieldStyle(.roundedBorder).focused($searching)
                .accessibilityLabel(kind == .source ? L("Audio", "Search Apps") : L("Audio", "Search Devices"))
                .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                    guard !audio.refreshing, audio.routeError.isEmpty, !results.isEmpty else { return .ignored }
                    focused = key.key == .downArrow ? results.first?.id : results.last?.id
                    return .handled
                }
                .onSubmit {
                    guard !audio.refreshing, audio.routeError.isEmpty, let first = results.first else { return }
                    KeyboardUse.shared.reveal()
                    focused = first.id
                }
            if results.isEmpty || !audio.routeError.isEmpty {
                Text(audio.routeError.isEmpty ? L("Audio", "No matches. Try another search or refresh the list.") : audio.routeError)
                    .foregroundStyle(Color.detail).frame(minHeight: 70)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(results) { row in
                                choice(row)
                                    .choiceKeys(row.id, in: results.map(\.id), focus: $focused) { _ in }
                                    .id(row.id)
                            }
                        }.padding(3)
                    }
                    .onChange(of: focused) {
                        if let focused { reader.scrollTo(focused, anchor: .center) }
                    }
                    .onChange(of: results.map(\.id), initial: true) {
                        if let focused {
                            if results.contains(where: { $0.id == focused }) {
                                reader.scrollTo(focused, anchor: .center)
                                return
                            }
                            searching = true
                        }
                        guard let first = results.first else { return }
                        let selected = audio.selected(kind)
                        reader.scrollTo(term.isEmpty && results.contains(where: { $0.id == selected }) ? selected : first.id)
                    }
                }
                .frame(height: CGFloat(min(results.count, 5)) * 40 + 4)
                .scrollBounceBehavior(.basedOnSize)
                if results.contains(where: \.multiple) {
                    Text(L("Audio", "Sukut filters one stream at a time. Other streams from the same app keep their original sound."))
                        .font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                } else if results.count == 1 && results.first?.id == "" && !audio.refreshing && term.isEmpty {
                    Text(kind == .source ? L("Audio", "Play audio in an app, then refresh.") : L("Audio", "No other devices found."))
                        .foregroundStyle(Color.detail)
                }
            }
            HStack {
                if audio.refreshing {
                    Text(L("Audio", "Refreshing…")).foregroundStyle(Color.detail)
                } else if primary.count < routes.count && term.isEmpty && audio.routeError.isEmpty {
                    Button(showAll ? L("Audio", "Show Less") : L("Audio", "Show All")) { showAll.toggle() }
                        .buttonStyle(KeyLinkStyle())
                        .accessibilityLabel(showAll ? L("Audio", "Show Less") : L("Audio", "Show All"))
                }
                Spacer()
                Button(L("Core", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(16).frame(width: 348)
            .onAppear { audio.refresh(); searching = true }
            .onExitCommand { dismiss() }
    }

    private func choice(_ row: AudioRoute) -> some View {
        let current = row.id == audio.selected(kind)
        return Button {
            audio.choose(kind, id: row.id)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                } else {
                    Image(systemName: row.symbol ?? (row.id.isEmpty ? "macbook" : kind.symbol))
                        .font(.system(size: 16)).frame(width: 22)
                }
                Text(row.name).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.running {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                }
                if current { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }.padding(.horizontal, 9).padding(.vertical, 3).frame(minHeight: 38)
                .background(Color.accentColor.opacity(current ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(QuietButtonStyle()).accessibilityLabel(row.name)
            .accessibilityValue(row.running ? L("Audio", "Audio output active") : "")
            .accessibilityAddTraits(current ? .isSelected : [])
            .help(row.name).disabled(audio.phase.busy || audio.refreshing)
    }
}
