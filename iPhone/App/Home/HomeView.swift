import SwiftUI

/// The first screen: the power card, the modes, the websites and the person's own videos.
struct HomeView: View {
    let browser: BrowserController
    @State private var sites = Sites.shared
    @State private var editing: Site?
    @State private var adding = false
    @State private var arranging = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let tab = browser.tabs.current
        NavigationStack {
            GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PowerCard(sukut: browser.sukut, short: space.size.height < 560).padding(.bottom, 20)
                    SectionTitle(L("Audio mode", "وضع الصوت")).padding(.bottom, 10)
                    ModePicker(sukut: browser.sukut, named: false).padding(.bottom, 18)
                    HStack {
                        SectionTitle(L("Websites", "المواقع"))
                        Spacer()
                        Button { arranging = true } label: { Text(L("Edit", "تعديل")).font(.footnote.weight(.semibold)).foregroundStyle(Color.sukut).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }.padding(.vertical, -6)
                            .accessibilityLabel(L("Edit websites", "تعديل المواقع"))
                    }.padding(.bottom, 6)
                    websites.padding(.bottom, 20)
                    SectionTitle(L("Your videos", "مقاطعك")).padding(.bottom, 10)
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        video(L("Gallery", "المعرض"), "photo.on.rectangle", "home-gallery") { browser.openGallery() }
                        video(L("Open a video", "فتح فيديو"), "folder", "home-file") { browser.chooseFile() }
                        video(filterTitle, "waveform", "home-files", active: FileList.shared.saving || !FileList.shared.unshared.isEmpty) { browser.showFiles() }
                    }.fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.margin).padding(.top, 6).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            }
            .background { ZStack { Color.page; HomeGrid() }.ignoresSafeArea() }
            .navigationTitle(L("Sukut", "سُكوت")).toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                if tab.hasPage {
                    ToolbarItem(placement: .topBarTrailing) { Button(L("Return to page", "العودة إلى الصفحة"), systemImage: "arrow.uturn.forward") { browser.returnToPage() } }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) { Button(L("Settings", "الإعدادات"), systemImage: "gearshape") { browser.showSettings() }.accessibilityIdentifier("settings") }
            }
        }
        .tint(.sukut)
        .sheet(isPresented: $adding) { SiteEditor(site: nil) }
        .sheet(item: $editing) { SiteEditor(site: $0) }
        .sheet(isPresented: $arranging) { SitesArranger() }
    }

    private var websites: some View {
        Card(padding: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 130 : 72, maximum: 150), spacing: 4, alignment: .top)], spacing: 6) {
                ForEach(sites.all) { site in
                    Button { browser.open(site.url) } label: { SiteTile(name: site.name, symbol: site.symbol) }
                        .buttonStyle(PressStyle()).accessibilityLabel(site.name)
                        .contextMenu {
                            Button(L("Open in new tab", "فتح في تبويب جديد"), systemImage: "plus.square.on.square") { if let url = URL(string: site.url) { browser.openInNewTab(url) } }
                            Button(L("Edit", "تعديل"), systemImage: "pencil") { editing = site }
                            Button(L("Remove", "إزالة"), systemImage: "trash", role: .destructive) { withAnimation { sites.remove(site) } }
                        }
                }
                Button { adding = true } label: { SiteTile(name: L("Add website", "إضافة موقع"), symbol: "plus", plain: true) }.buttonStyle(PressStyle()).accessibilityIdentifier("add-website")
            }
        }
    }
    /// Also says how far the copies are, because they go on while the person does something else.
    private var filterTitle: String {
        let list = FileList.shared, ready = list.unshared.count
        if list.saving { return L("Filtering… ", "جارٍ الترشيح… ") + percent(list.share) }
        return ready > 1 ? L("\(ready) copies ready", ready == 2 ? "نسختان جاهزتان" : ready <= 10 ? "\(ready) نسخ جاهزة" : "\(ready) نسخة جاهزة") : ready == 1 ? L("Copy ready", "نسختك جاهزة") : L("Filter a file", "ترشيح ملف")
    }
    private func video(_ title: String, _ symbol: String, _ id: String, active: Bool = false, _ action: @escaping () -> Void) -> some View {
        let large = type.isAccessibilitySize
        return Button(action: action) {
            Card(radius: Theme.small + 2, padding: 0) {
                let inner = large ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
                inner {
                    Image(systemName: symbol).font(.title3).foregroundStyle(Color.sukut).frame(minWidth: 28, minHeight: 24).accessibilityHidden(true)
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(active ? Color.sukut : Color.primary).monospacedDigit()
                        .multilineTextAlignment(large ? .leading : .center).lineLimit(large ? 3 : 2).minimumScaleFactor(0.8)
                }
                .padding(.vertical, 13).padding(.horizontal, large ? 20 : 6)
                .frame(maxWidth: .infinity, minHeight: 72, maxHeight: large ? nil : .infinity, alignment: large ? .leading : .center)
            }
        }.buttonStyle(PressStyle()).accessibilityIdentifier(id)
    }
}

struct SiteTile: View {
    @ScaledMetric(relativeTo: .caption) private var side = 56
    let name: String, symbol: String?
    var plain = false
    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                if plain { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.detail.opacity(0.7), style: StrokeStyle(lineWidth: 1.3, dash: [5, 4])) } else { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.inset) }
                if let symbol { Image(systemName: symbol).font(.system(size: side * 0.38, weight: .medium)) } else { Text(String(name.first(where: \.isLetter) ?? name.first ?? "•").uppercased()).font(.system(size: side * 0.42, weight: .semibold, design: .rounded)) }
            }.foregroundStyle(plain ? Color.detail : .sukut).frame(width: min(side, 92), height: min(side, 92))
            Text(name).font(.caption).foregroundStyle(Color.primary).lineLimit(2).multilineTextAlignment(.center)
        }.padding(.vertical, 8).frame(maxWidth: .infinity).contentShape(.rect)
    }
}
