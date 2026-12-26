import SwiftUI

/// Typing an address or words to search for. Suggests only the person's own websites, and sends nothing while typing.
struct AddressView: View {
    @Environment(\.dismiss) private var dismiss
    let browser: BrowserController
    @State private var text: String
    @FocusState private var typing: Bool
    @ScaledMetric(relativeTo: .body) private var icon = 18
    private let start: String

    init(browser: BrowserController, start: String) {
        self.browser = browser
        self.start = start
        _text = State(initialValue: start)
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [Site] {
        let words = words
        return words.isEmpty || words == start ? Sites.shared.all : Sites.shared.all.filter { $0.name.localizedCaseInsensitiveContains(words) || $0.host.localizedCaseInsensitiveContains(words) }
    }

    var body: some View {
        List {
            if !words.isEmpty, words != start {
                Section {
                    let target = Address.destination(words), search = Preferences.shared.search, searches = target != nil && target == search.address(for: words)
                    row(symbol: target == nil ? "exclamationmark.triangle" : searches ? "magnifyingglass" : "globe", title: words,
                        detail: target == nil ? L("Check this address. Sukut can’t open it.", "تحقّق من هذا العنوان. لا يستطيع سُكوت فتحه.") : searches ? L("Search with \(search.title)", "البحث باستخدام \(search.title)") : L("Open website", "فتح الموقع")) { go() }
                        .disabled(target == nil)
                }.listRowBackground(Color.card)
            }
            if !matches.isEmpty {
                Section {
                    ForEach(matches) { site in row(symbol: site.symbol ?? "globe", title: site.name, detail: isolated(site.host)) { open(URL(string: site.url)) } }
                } header: { Text(L("Websites", "المواقع")).foregroundStyle(Color.detail) }.listRowBackground(Color.card)
            }
        }
        .scrollContentBackground(.hidden).background { Color.page.ignoresSafeArea() }.scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(L("Search or enter a website", "ابحث أو أدخل عنوان موقع"), text: $text)
                        .focused($typing).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit(go)
                        .accessibilityIdentifier("address-field")
                    if !text.isEmpty {
                        Button { text = ""; typing = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 40, height: 44).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel(L("Clear", "مسح"))
                    }
                }.padding(.leading, 16).padding(.trailing, 5).frame(minHeight: 50).glassEffect(.regular.interactive(), in: .capsule)
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 50, height: 50).contentShape(.circle) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(L("Cancel", "إلغاء"))
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.horizontal, 18).padding(.vertical, 10)
        }
        .onAppear { typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // Typing replaces the old address, so it is selected as soon as the field can be edited.
            guard let field = note.object as? UITextField, !start.isEmpty, text == start else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
        .accessibilityAction(.escape) { dismiss() }
    }

    private func row(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: min(icon, 34))).foregroundStyle(Color.sukut).frame(width: min(icon, 34) * 1.4).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text(title).foregroundStyle(Color.primary).lineLimit(2); Text(detail).font(.footnote).foregroundStyle(Color.detail).lineLimit(detail.contains(" ") ? nil : 1).minimumScaleFactor(0.6) }
                Spacer(minLength: 0)
            }.contentShape(.rect)
        }
    }
    private func go() { open(Address.destination(text)) }
    private func open(_ url: URL?) {
        guard let url else { return }
        dismiss()
        browser.open(url)
    }
}
