import SwiftUI

struct FileList: View {
    @Environment(FileModel.self) private var files
    @FocusState private var focus: FileItem.ID?
    @State private var confirming = false
    let compact: Bool

    var body: some View {
        Card(padding: compact ? 10 : 14) {
            VStack(spacing: compact ? 5 : 8) {
                HStack {
                    Text(files.items.count == 1 ? L("Files", "Your file") : L("Files", "Your files (%d)", files.items.count))
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(action: files.chooseFiles) {
                        Label(L("Files", "Add Files…"), systemImage: "plus")
                    }
                    Button(L("Files", "Clear")) {
                        if files.saving || files.items.contains(where: \.busy) { confirming = true }
                        else { files.clear() }
                    }
                }
                Divider()
                // Rows out of sight don't exist for VoiceOver and Tab in a lazy stack, so only very long lists use it.
                if files.items.count <= 60 {
                    ForEach(files.items) { item in row(item) }
                } else {
                    LazyVStack(spacing: compact ? 5 : 8) {
                        ForEach(files.items) { item in row(item) }
                    }
                }
            }
        }
        .alert(L("Files", "Stop saving?"), isPresented: $confirming) {
            Button(L("Files", "Keep Saving"), role: .cancel) {}
            Button(L("Files", "Stop"), role: .destructive, action: files.clear)
        } message: {
            Text(L("Files", "The unfinished copy will be removed. Your original stays as it is."))
        }
    }

    private func row(_ item: FileItem) -> some View {
        let selected = files.current === item
        let detail = detail(item)
        return HStack(spacing: 8) {
            Button {
                focus = item.id
                files.select(item)
            } label: {
                HStack(spacing: 10) {
                    thumbnail(item)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "\u{2068}" + item.name + "\u{2069}").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(detail).font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                        if item.state == .saving { ProgressView(value: item.progress) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if item.state == .failed { Image(systemName: "exclamationmark.triangle") }
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: KeyLinkStyle.color)) }
                }
                .padding(7)
            }
            .buttonStyle(QuietButtonStyle()).environment(\.keyboardInside, 10)
            .focused($focus, equals: item.id)
            .accessibilityLabel(item.name).accessibilityValue(detail)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(item.name)
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard let index = files.items.firstIndex(where: { $0 === item }) else { return .ignored }
                let next = index + (key.key == .upArrow ? -1 : 1)
                if files.items.indices.contains(next) {
                    focus = files.items[next].id
                    files.select(files.items[next])
                }
                return .handled
            }
            .onKeyPress(keys: [.delete, .deleteForward, KeyEquivalent("\u{7f}")], phases: .down) { key in
                guard key.modifiers.isEmpty, !item.busy else { return .ignored }
                remove(item)
                return .handled
            }
            .onDeleteCommand { if !item.busy { remove(item) } }
            HStack(spacing: 10) { actions(item) }
                .labelStyle(.iconOnly).buttonStyle(KeyButtonStyle(.plain))
                .foregroundStyle(Color.detail).padding(.trailing, 9)
        }
        .background(Color.accentColor.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 10))
        .contextMenu { actions(item) }
    }

    private func remove(_ item: FileItem) {
        files.remove(item)
        focus = files.current?.id
    }

    @ViewBuilder private func actions(_ item: FileItem) -> some View {
        if item.busy {
            Button { files.cancel(item) } label: { Label(L("Core", "Cancel"), systemImage: "stop.circle") }
                .help(L("Core", "Cancel")).accessibilityValue(item.name)
        } else {
            if item.state == .saved { CopyButtons(item: item) }
            Button { remove(item) } label: { Label(L("Files", "Remove from the List"), systemImage: "xmark.circle") }
                .help(L("Files", "Remove from the List")).accessibilityValue(item.name)
        }
    }

    private func thumbnail(_ item: FileItem) -> some View {
        Color.accentColor.opacity(0.10)
            .frame(width: compact ? 46 : 56, height: compact ? 30 : 36)
            .overlay {
                if let image = item.picture { Image(nsImage: image).resizable().scaledToFill() }
                else { Image(systemName: item.hasPicture ? "film" : "music.note").foregroundStyle(Color.detail) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func detail(_ item: FileItem) -> String {
        switch item.state {
        case .failed: return item.problem
        case .waiting: return L("Files", "Waiting")
        case .saving: return L("Files", "Filtering…") + " " + isolated("\(Int(item.progress * 100))%")
        case .saved: return L("Files", "Your copy is ready")
        case .ready:
            guard item.known else { return L("Files", "Reading…") }
            let time = item.whole ? fileTime(item.length) : fileTime(item.start, exact: true) + " – " + fileTime(item.end, exact: true)
            var parts = [isolated(time), item.choice.mode.title]
            if item.hasPicture && !item.savesVideo { parts.append(L("Files", "Sound only")) }
            return parts.joined(separator: " · ")
        }
    }
}

struct CopyButtons: View {
    @Environment(FileModel.self) private var files
    let item: FileItem

    var body: some View {
        Button { open(show: false) } label: { Label(L("Files", "Play the Copy"), systemImage: "play.fill") }
            .help(L("Files", "Play the Copy")).accessibilityValue(item.name)
        Button { open(show: true) } label: { Label(L("Video", "Show in Finder"), systemImage: "folder") }
            .help(L("Video", "Show in Finder")).accessibilityValue(item.name)
    }

    private func open(show: Bool) {
        files.pause()
        if let url = item.saved, item.copyIsThere {
            if show { NSWorkspace.shared.activateFileViewerSelecting([url]); return }
            if NSWorkspace.shared.open(url) { return }
        }
        let message = L("Files", "This copy can’t be opened here. It may have been moved.")
        item.fail(message)
        announce(message)
    }
}
