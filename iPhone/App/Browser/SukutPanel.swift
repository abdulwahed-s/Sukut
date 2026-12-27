import SwiftUI

/// The Sukut control over a page or a video: on and off, what you hear now, the mode, and ads for this site.
struct SukutPanel: View {
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var sukut: Sukut
    let sound: () -> SoundState, work: () -> Double
    var page: BrowserTab?
    weak var browser: BrowserController?
    var close: () -> Void = {}
    var measured: (CGFloat) -> Void = { _ in }

    /// In large text the content scrolls below a header of its own, so nothing ends up under Close.
    private var header: CGFloat { type.isAccessibilitySize ? 55 : 0 }

    var body: some View {
        let state = sound()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    PowerButton(sukut: sukut, state: state, size: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.title).font(.title3.weight(.semibold)).padding(.trailing, type.isAccessibilitySize ? 0 : 40)
                        Text(state.detail(sukut)).font(.subheadline).foregroundStyle(Color.glassDetail)
                        #if DEBUG
                        // Development only: how hard the engine works. It must stay well below 20 ms.
                        TimelineView(.periodic(from: .now, by: 1)) { _ in if work() > 0 { Text(isolated(String(format: "%.1f / 20 ms", work()))).font(.caption.monospacedDigit()).foregroundStyle(Color.glassDetail) } }
                        #endif
                    }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                }
                ModePicker(sukut: sukut)
                if let page, let browser { AdSwitch(tab: page, browser: browser) }
            }
            .padding(.horizontal, 20).padding(.top, header > 0 ? 4 : 26).padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0 + header) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .clipShape(BelowHeader())
        .padding(.top, header)
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).background(.quaternary, in: .circle).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(.plain).padding(.top, 11).padding(.trailing, 11).accessibilityLabel(L("Close", "إغلاق"))
        }
    }
}

/// Cuts only at the top. The content may still run below the home indicator.
private struct BelowHeader: Shape {
    func path(in space: CGRect) -> Path { Path(CGRect(x: space.minX - 60, y: space.minY, width: space.width + 120, height: space.height + 300)) }
}

private struct AdSwitch: View {
    let tab: BrowserTab, browser: BrowserController
    @State private var blocks = true
    var body: some View {
        let everywhere = tab.live?.ads.isOn ?? true
        Card(radius: Theme.small + 2, padding: 16) {
            Toggle(isOn: Binding(get: { blocks }, set: { blocks = $0; browser.setAdBlocking($0) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Block ads here", "حجب الإعلانات هنا")).font(.subheadline.weight(.semibold))
                    Text(everywhere ? isolated(tab.host) : L("Ad blocking is off in Settings.", "حجب الإعلانات متوقّف من الإعدادات.")).font(.footnote).foregroundStyle(Color.detail).lineLimit(everywhere ? 1 : nil).minimumScaleFactor(everywhere ? 0.5 : 1)
                }
            }.tint(.sukut).disabled(!everywhere)
        }
        .onAppear { blocks = tab.live?.ads.isBlocking(on: tab.url) ?? true }
        .onChange(of: tab.host) { blocks = tab.live?.ads.isBlocking(on: tab.url) ?? true }
    }
}

/// A system sheet as tall as its content. The page or video stays visible and usable behind it.
final class PanelController: UIHostingController<SukutPanel> {
    private var height: CGFloat = 330
    /// The page it describes. It closes when another tab comes to the front.
    weak var shownTab: BrowserTab?
    init(_ panel: SukutPanel) {
        super.init(rootView: panel)
        rootView.close = { [weak self] in self?.dismiss(animated: true) }
        rootView.measured = { [weak self] new in
            guard let self, abs(new - self.height) > 1 else { return }
            self.height = new
            self.sheetPresentationController?.animateChanges { self.sheetPresentationController?.invalidateDetents() }
        }
        guard let sheet = sheetPresentationController else { return }
        let fitting = UISheetPresentationController.Detent.Identifier("content")
        sheet.detents = [.custom(identifier: fitting) { [weak self] context in min(self?.height ?? 330, context.maximumDetentValue) }]
        sheet.largestUndimmedDetentIdentifier = fitting
        sheet.prefersGrabberVisible = true
        sheet.prefersEdgeAttachedInCompactHeight = true
        sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = false
    }
    @MainActor required dynamic init?(coder: NSCoder) { nil }
    override func viewDidLoad() { super.viewDidLoad(); view.backgroundColor = .clear }
}
