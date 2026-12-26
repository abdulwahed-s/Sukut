import SwiftUI

/// The glass controls over Home and pages. They shrink while a page scrolls, but the Sukut button stays.
struct BrowserBar: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    let browser: BrowserController, tabs: TabStore
    @Bindable var model: BarModel
    @Namespace private var glass
    private var tab: BrowserTab { tabs.current }

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            if tab.showsHome {
                HStack(spacing: 10) { searchField; tabsButton.frame(width: 50, height: 50).glassEffect(.regular.interactive(), in: .circle).glassEffectID("tools", in: glass) }
            } else if model.small {
                HStack(spacing: 8) { smallAddress; sukutButton(38) }
            } else if model.compact {
                HStack(spacing: 10) {
                    HStack(spacing: 0) { back; forward; home }.frame(width: 150, height: 48).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("tools", in: glass)
                    address
                    HStack(spacing: 0) { share; tabsButton }.frame(width: 100, height: 48).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("more", in: glass)
                    sukutButton(48)
                }
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 10) { address; sukutButton(50) }
                    HStack(spacing: 0) { back; forward; home; share; tabsButton }
                        .frame(height: 50).padding(.horizontal, 6).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("tools", in: glass)
                }
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 18 + model.sides).padding(.top, 8)
        .padding(.bottom, model.small ? max(6, model.bottom - 16) : max(10, model.bottom - 8))
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { browser.barMeasured($0) }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(still ? .easeInOut(duration: 0.15) : .smooth(duration: 0.32), value: model.small)
        .animation(still ? nil : .smooth(duration: 0.3), value: tab.showsHome)
    }

    // MARK: Address

    private var searchField: some View {
        Button { browser.editAddress() } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(L("Search or enter a website", "ابحث أو أدخل عنوان موقع")).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }.padding(.horizontal, 18).frame(height: 50).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("address", in: glass)
        .accessibilityLabel(L("Search or enter a website", "ابحث أو أدخل عنوان موقع")).accessibilityAddTraits(.isSearchField)
    }

    private var address: some View {
        HStack(spacing: 0) {
            pageMenu
            Button { browser.editAddress() } label: {
                HStack(spacing: 5) {
                    if !tab.isSecure, tab.hasPage { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Color.caution) }
                    Text(isolated(tab.host)).fontWeight(.medium).lineLimit(1).truncationMode(.head)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Address", "العنوان")).accessibilityValue(tab.host + (tab.isSecure ? "" : ", " + L("not secure", "غير آمن")))
            .accessibilityHint(L("Opens search and address", "يفتح البحث والعنوان"))
            Button { if tab.loading { tab.live?.web.stopLoading() } else { browser.reload() } } label: {
                Image(systemName: tab.loading ? "xmark" : "arrow.clockwise").contentTransition(.symbolEffect(.replace)).frame(width: 46, height: 48).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(tab.loading ? L("Stop loading", "إيقاف التحميل") : L("Reload", "إعادة التحميل"))
            .accessibilityShowsLargeContentViewer()
        }
        .frame(height: model.compact ? 48 : 50)
        .overlay(alignment: .bottomLeading) {
            if tab.loading, tab.progress < 1 {
                GeometryReader { space in Capsule().fill(Color.sukut).frame(width: space.size.width * tab.progress, height: 2.5).frame(maxHeight: .infinity, alignment: .bottom) }
                    .animation(.easeOut(duration: 0.25), value: tab.progress).accessibilityHidden(true)
            }
        }
        .clipShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule).glassEffectID("address", in: glass)
    }

    private var pageMenu: some View {
        let blocks = tab.live?.ads.isBlocking(on: tab.url) ?? true
        return Menu {
            Section(tab.host) {
                Toggle(isOn: Binding(get: { blocks }, set: { browser.setAdBlocking($0) })) { Label(L("Block ads on this site", "حجب الإعلانات في هذا الموقع"), systemImage: "shield") }
                    .disabled(!(tab.live?.ads.isOn ?? true))
            }
            if let url = tab.url, !Sites.shared.contains(url) {
                Button(L("Add to Home", "إضافة إلى الرئيسية"), systemImage: "plus.square") { Sites.shared.add(Site(name: tab.title.isEmpty ? tab.host : String(tab.title.prefix(30)), url: url.absoluteString)) }
            }
            Button(L("Find on page", "البحث في الصفحة"), systemImage: "text.magnifyingglass") { tab.live?.web.findInteraction?.presentFindNavigator(showingReplace: false) }
            Button(L("Copy link", "نسخ الرابط"), systemImage: "doc.on.doc") { UIPasteboard.general.url = tab.url }
        } label: {
            Image(systemName: blocks ? "shield.fill" : "shield.slash").frame(width: 46, height: 48).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain)
        .accessibilityLabel(L("Page options", "خيارات الصفحة")).accessibilityValue(blocks ? L("Ads are blocked on this site", "الإعلانات محجوبة في هذا الموقع") : L("Ads are allowed on this site", "الإعلانات مسموحة في هذا الموقع"))
        .id(tab.id)
    }

    private var smallAddress: some View {
        Button { browser.setSmall(false) } label: {
            HStack(spacing: 5) {
                if !tab.isSecure, tab.hasPage { Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(Color.caution) }
                Text(isolated(tab.host)).font(.footnote.weight(.medium)).lineLimit(1).truncationMode(.head)
            }.padding(.horizontal, 16).frame(height: 38).frame(maxWidth: 220).fixedSize(horizontal: true, vertical: false).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).glassEffectID("address", in: glass)
        .accessibilityLabel(tab.host + (tab.isSecure ? "" : ", " + L("not secure", "غير آمن"))).accessibilityHint(L("Shows the browser buttons", "يُظهر أزرار المتصفّح"))
    }

    // MARK: Buttons

    /// Colored only while Sukut is on, and the symbol always says the same as the color.
    private func sukutButton(_ size: CGFloat) -> some View {
        let state = tab.state, tint: Color? = state == .off ? nil : state.staysMuted ? Color.caution.fixed(scheme) : browser.sukut.mode.color.fixed(scheme)
        return Button { browser.showSukut() } label: {
            SukutGlyph(state: state, sukut: browser.sukut, size: size).foregroundStyle(tint == nil ? Color.primary : Color.ink.fixed(scheme)).frame(width: size, height: size).contentShape(.circle)
        }
        .buttonStyle(.plain).glassEffect(.regular.tint(tint).interactive(), in: .circle).glassEffectID("sukut", in: glass)
        .accessibilityLabel(L("Sukut", "سُكوت")).accessibilityValue(state.title).accessibilityHint(L("Opens the sound controls", "يفتح أدوات الصوت"))
        .accessibilityIdentifier("sukut-button").accessibilityShowsLargeContentViewer()
    }
    private func tool(_ symbol: String, _ label: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect) }
            .buttonStyle(.plain).opacity(enabled ? 1 : 0.35).disabled(!enabled).accessibilityLabel(label)
            .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
    }
    private var back: some View { tool("chevron.backward", L("Back", "رجوع")) { browser.goBack() } }
    private var forward: some View { tool("chevron.forward", L("Forward", "للأمام"), enabled: tab.canGoForward) { browser.goForward() } }
    private var home: some View { tool("house", L("Home", "الرئيسية")) { browser.showHome() } }
    private var share: some View { tool("square.and.arrow.up", L("Share", "مشاركة"), enabled: tab.hasPage) { browser.share() } }
    private var tabsButton: some View {
        tool("square.on.square", L("Tabs", "التبويبات")) { browser.showTabs() }.accessibilityValue("\(tabs.tabs.count)")
            .contextMenu { Button(L("New tab", "تبويب جديد"), systemImage: "plus") { browser.keepPicture(); tabs.add() } }
    }
}

/// Covers a page that did not open.
struct PageNotice: View {
    @Environment(\.dynamicTypeSize) private var type
    let tabs: TabStore
    var body: some View {
        let tab = tabs.current
        ScrollView {
            if let problem = tab.problem {
                VStack(spacing: 14) {
                    // The largest texts need the room, so that the button stays above the bars.
                    if !type.isAccessibilitySize { Image(systemName: problem.symbol).font(.system(size: 44, weight: .regular)).foregroundStyle(Color.detail).padding(.bottom, 6).accessibilityHidden(true) }
                    Text(problem.title).font(.title2.weight(.semibold))
                    if !tab.host.isEmpty { Text(isolated(tab.host)).font(.subheadline).foregroundStyle(Color.detail) }
                    Text(problem.detail).foregroundStyle(Color.detail)
                    Button(L("Try again", "إعادة المحاولة")) { tab.browser?.reload() }.buttonStyle(MainButtonStyle()).frame(maxWidth: 320).padding(.top, 12)
                }.multilineTextAlignment(.center).padding(.horizontal, 32).padding(.vertical, type.isAccessibilitySize ? 12 : 32).frame(maxWidth: .infinity)
            }
        }
        .defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize).background(Color.page)
    }
}
