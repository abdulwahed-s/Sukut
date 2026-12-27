import SwiftUI

struct FileActions: View {
    @Environment(FileModel.self) private var files
    let item: FileItem
    let narrow: Bool

    var body: some View {
        let single = files.items.count == 1
        let stacked = narrow && (!single || item.state == .saved)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            Group {
                if files.saving { progress } else { destination }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if item.state == .saved {
                    CopyButtons(item: item)
                    if !files.open.isEmpty { filterAll }
                } else if single {
                    if !files.saving {
                        Button(L("Files", "Filter and Save…")) { files.filter([item]) }
                            .buttonStyle(KeyButtonStyle(.borderedProminent)).disabled(!item.known || !item.open)
                    }
                } else if !files.saving || !files.open.isEmpty {
                    // More files can join the line while others are being saved.
                    Button(L("Files", "Filter This File")) { files.filter([item]) }
                        .disabled(!item.known || !item.open)
                    filterAll
                }
            }
            .controlSize(narrow ? .regular : .large)
            .fixedSize()
        }
    }

    private func change(_ folder: URL) -> some View {
        Button(L("Files", "Change…")) { files.chooseFolder() }
            .buttonStyle(KeyLinkStyle()).fixedSize().accessibilityLabel(L("Files", "Change the folder"))
            .accessibilityValue(folder.lastPathComponent)
    }

    private var filterAll: some View {
        Button(L("Files", "Filter All (%d)", files.open.count)) { files.filter(files.open) }
            .buttonStyle(KeyButtonStyle(.borderedProminent)).disabled(files.open.isEmpty)
    }

    private var progress: some View {
        HStack(spacing: 12) {
            Text(files.lined > 1 ? L("Files", "%d of %d", files.through + 1, files.lined) : L("Files", "Filtering…"))
                .monospacedDigit().fixedSize()
            ProgressView(value: files.share).accessibilityLabel(L("Files", "Filtering…"))
            Button(L("Core", "Cancel"), action: files.cancelAll).fixedSize()
        }
    }

    @ViewBuilder private var destination: some View {
        // The list with the same news can be out of sight in a small window.
        if item.state == .saved {
            Label(L("Files", "Your copy is ready"), systemImage: "checkmark.circle.fill")
        } else if item.state == .failed {
            HStack {
                Label(item.problem, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                if let folder = files.folder, files.items.count > 1 { change(folder) }
            }
        } else if let folder = files.folder, files.items.count > 1 {
            HStack {
                Label(folder.lastPathComponent, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Color.detail).help(folder.path)
                change(folder)
            }
        } else {
            Label(L("Files", "Your original stays as it is."), systemImage: "checkmark.shield")
                .font(.callout).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}
