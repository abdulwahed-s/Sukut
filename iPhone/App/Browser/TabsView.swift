import SwiftUI

/// The open tabs as cards. Pictures are kept in memory only.
struct TabsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    let browser: BrowserController, tabs: TabStore

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: type.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 16)], spacing: 20) {
                        ForEach(tabs.tabs) { tab in card(tab).id(tab.id) }
                    }.padding(Theme.margin).animation(still ? nil : .snappy(duration: 0.28), value: tabs.tabs.count)
                }.task {
                    // The cards must exist before one of them can be shown.
                    try? await Task.sleep(for: .milliseconds(30))
                    reader.scrollTo(tabs.current.id, anchor: .center)
                }
            }
            .background(Color.page)
            .navigationTitle(arabic ? "التبويبات (\(tabs.tabs.count))" : tabs.tabs.count == 1 ? "1 tab" : "\(tabs.tabs.count) tabs").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .bottomBar) { Button(L("Close all tabs", "إغلاق كل التبويبات"), systemImage: "trash", role: .destructive) { asks = true }
                    .confirmationDialog(L("Close all tabs?", "هل تريد إغلاق كل التبويبات؟"), isPresented: $asks, titleVisibility: .visible) { Button(L("Close all tabs", "إغلاق كل التبويبات"), role: .destructive) { tabs.closeAll(); dismiss() } } }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { Button(L("New tab", "تبويب جديد"), systemImage: "plus") { tabs.add(); dismiss() }.accessibilityIdentifier("new-tab") }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { Button(L("Done", "تم"), systemImage: "checkmark", role: .confirm) { dismiss() } }
            }
        }.tint(.sukut)
    }
    @State private var asks = false

    private func card(_ tab: BrowserTab) -> some View {
        let current = tab === tabs.current
        return VStack(spacing: 8) {
            Button { tabs.select(tab); dismiss() } label: {
                Color.card.aspectRatio(0.72, contentMode: .fit)
                    .overlay(alignment: .top) {
                        if tab.showsHome { SeenWaves(size: 92).foregroundStyle(Color.sukut).frame(maxHeight: .infinity) }
                        else if let picture = tab.picture { Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill) }
                        else { Image(systemName: "globe").font(.largeTitle).foregroundStyle(Color.detail).frame(maxHeight: .infinity) }
                    }
                    .clipShape(.rect(cornerRadius: Theme.small, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: Theme.small, style: .continuous).strokeBorder(current ? Color.sukut : .line, lineWidth: current ? 2.5 : 1) }
            }
            .buttonStyle(PressStyle()).accessibilityLabel(tab.name).accessibilityAddTraits(current ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                Button { tabs.close(tab) } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 32, height: 32).glassEffect(.regular.interactive(), in: .circle).frame(width: 44, height: 44).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel(L("Close \(tab.name)", "إغلاق \(tab.name)"))
            }
            Text(tab.name).font(.footnote.weight(current ? .semibold : .regular)).lineLimit(1).accessibilityHidden(true)
        }
    }
}
