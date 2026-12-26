import SwiftUI
import WebKit

struct SettingsView: View {
    let browser: BrowserController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Bindable private var preferences = Preferences.shared
    @State private var icon = AppIcon.current
    @State private var intro = false
    @State private var clearing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    general
                    SettingsGroup(L("Sound", "الصوت")) {
                        Toggle(isOn: $preferences.startsOn) {
                            SettingLabel("power", L("Turn on when Sukut opens", "تشغيل سُكوت عند فتح التطبيق"),
                                         L("This takes effect the next time Sukut starts.",
                                           "يسري هذا الخيار عند تشغيل سُكوت في المرّة القادمة."))
                        }
                        .accessibilityIdentifier("starts-on")
                    }
                    BrowserSettings(browser: browser, clearing: $clearing)
                    about
                }
                .padding(Theme.margin)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .disabled(clearing)
            .interactiveDismissDisabled(clearing)
            .navigationTitle(L("Settings", "الإعدادات"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done", "تم"), systemImage: "checkmark") { dismiss() }
                        .disabled(clearing)
                }
            }
            .sheet(isPresented: $intro) {
                IntroView { intro = false }
            }
        }
        .tint(.sukut)
    }

    private var general: some View {
        SettingsGroup(L("General", "عام")) {
            VStack(alignment: .leading, spacing: 12) {
                SettingLabel("circle.lefthalf.filled", L("Appearance", "المظهر"))
                if type.isAccessibilitySize {
                    ForEach(Preferences.Appearance.allCases) { look in
                        Button { preferences.appearance = look } label: {
                            HStack {
                                Text(look.title)
                                Spacer()
                                if preferences.appearance == look {
                                    Image(systemName: "checkmark").foregroundStyle(Color.sukut)
                                }
                            }.contentShape(.rect)
                        }
                        .accessibilityAddTraits(preferences.appearance == look ? .isSelected : [])
                    }
                } else {
                    Picker(L("Appearance", "المظهر"), selection: $preferences.appearance) {
                        ForEach(Preferences.Appearance.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .sensoryFeedback(.selection, trigger: preferences.appearance)
            Divider()
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                HStack {
                    SettingLabel("globe", L("Language", "اللغة"),
                                 L("Choose Sukut’s language in iPhone Settings.", "اختر لغة سُكوت من صفحة التطبيق في إعدادات iPhone."))
                    Image(systemName: "arrow.up.forward").font(.body).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(Color.detail).accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            Divider()
            NavigationLink { IconChooser(icon: $icon) } label: {
                HStack(spacing: 12) {
                    icon.preview(size: 48)
                    SettingLabel(nil, L("App icon", "أيقونة التطبيق"), icon.title)
                    chevron
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("choose-icon")
        }
    }

    private var about: some View {
        SettingsGroup(L("Help and about", "المساعدة ومعلومات التطبيق")) {
            NavigationLink { SettingsHelp() } label: {
                HStack {
                    SettingLabel("questionmark.circle", L("Help", "المساعدة"))
                    chevron
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("help")
            Divider()
            Button { browser.pausePages(); intro = true } label: {
                SettingLabel("play.rectangle", L("Show introduction again", "عرض المقدّمة مجددًا"))
                    .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("show-intro")
            Divider()
            SettingLabel("hand.raised", L("Privacy", "الخصوصية"),
                         L("Sukut filters sound on this iPhone and keeps no browsing history. It has no accounts and doesn’t track you. Websites may keep their own data, such as a sign-in, until you clear it here.",
                           "يُرشّح سُكوت الصوت على هذا الـ iPhone ولا يحتفظ بسجلّ تصفّحك. لا حسابات فيه ولا تتبّع. قد تحتفظ المواقع ببياناتها، مثل تسجيل الدخول، إلى أن تمسحها من هنا."))
            Divider()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            LabeledContent(L("Version", "الإصدار"), value: isolated(version))
                .font(.subheadline).foregroundStyle(Color.detail)
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward").font(.subheadline.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.detail).accessibilityHidden(true)
    }
}

private struct BrowserSettings: View {
    let browser: BrowserController
    // AdBlocker shares these defaults across pages. Reading them shouldn't create a web view on Home.
    private static var ads: AdBlocker { AdRules.shared }
    @Environment(\.dynamicTypeSize) private var type
    @State private var blocking = BrowserSettings.ads.isOn
    @State private var allowed = BrowserSettings.ads.allowed
    @Bindable private var preferences = Preferences.shared
    @State private var confirmClear = false
    @Binding var clearing: Bool
    @State private var cleared = false

    var body: some View {
        SettingsGroup(L("Browser", "المتصفّح")) {
            Toggle(isOn: $blocking) {
                SettingLabel("shield.lefthalf.filled", L("Block ads", "حجب الإعلانات"),
                             L("Applies to all sites except those you allow. Some ads may still appear.",
                               "يسري على كل المواقع عدا التي تستثنيها. قد تظهر بعض الإعلانات."))
            }
            .accessibilityIdentifier("block-ads")
            .onChange(of: blocking) { _, value in updateAds { Self.ads.isOn = value } }
            if !allowed.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Sites where ads are allowed", "مواقع يُسمح فيها بالإعلانات")).font(.subheadline.bold())
                    ForEach(allowed, id: \.self) { site in
                        HStack {
                            Text(isolated(site)).foregroundStyle(Color.detail)
                            Spacer()
                            Button {
                                updateAds { Self.ads.setBlocking(true, on: URL(string: "https://" + site)) }
                            } label: {
                                Image(systemName: "minus.circle").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .foregroundStyle(Color.sukut)
                            .accessibilityLabel(L("Remove \(isolated(site)) from exceptions", "إزالة \(isolated(site)) من الاستثناءات"))
                        }
                    }
                }
            }
            Divider()
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
            layout {
                SettingLabel("magnifyingglass", L("Search", "البحث")).accessibilityHidden(true)
                Picker(L("Search", "البحث"), selection: $preferences.search) {
                    ForEach(Preferences.Search.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)  // "DuckDuckGo" has to stay on one line
                .accessibilityIdentifier("search-engine")
            }
            Divider()
            Button { confirmClear = true } label: {
                HStack {
                    SettingLabel("trash", L("Clear website data", "مسح بيانات المواقع"),
                                 cleared ? L("Website data cleared.", "مُسحت بيانات المواقع.") : nil)
                    if clearing { ProgressView().accessibilityLabel(L("Clearing…", "جارٍ المسح…")) }
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityIdentifier("clear-website-data")
            .alert(L("Clear website data?", "هل تريد مسح بيانات المواقع؟"), isPresented: $confirmClear) {
                Button(L("Clear data", "مسح البيانات"), role: .destructive, action: clearData)
                Button(L("Cancel", "إلغاء"), role: .cancel) {}
            } message: {
                Text(L("This closes all tabs and signs you out of websites in Sukut.",
                       "سيُغلق سُكوت كل التبويبات ويسجّل خروجك من المواقع التي فتحتها فيه."))
            }
        }
    }

    private func updateAds(_ change: () -> Void) {
        browser.changeAds { _ in change() }
        allowed = Self.ads.allowed
    }

    private func clearData() {
        clearing = true
        cleared = false
        browser.tabs.closeAll()
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            clearing = false
            cleared = true
            AccessibilityNotification.Announcement(L("Website data cleared.", "مُسحت بيانات المواقع.")).post()
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle(title)
            Card {
                VStack(alignment: .leading, spacing: 15) { content }
                    .buttonStyle(.plain).multilineTextAlignment(.leading)
            }
        }
    }
}

private struct SettingLabel: View {
    let symbol: String?
    let title: String
    let detail: String?
    init(_ symbol: String?, _ title: String, _ detail: String? = nil) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let symbol {
                Image(systemName: symbol).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(Color.sukut).frame(width: 24).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).foregroundStyle(.primary)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.detail) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
