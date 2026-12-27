import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The whole app: Home, the page of the current tab, and the glass bar above both.
final class BrowserController: UIViewController, UIDocumentPickerDelegate, UIGestureRecognizerDelegate {
    private(set) var tabs: TabStore!
    let sukut = Sukut.shared, bar = BarModel()
    var filter: PageFilter { tabs.current.page().filter }
    var ads: AdBlocker { tabs.current.page().ads }
    var web: WKWebView { tabs.current.page().web }

    private let pages = UIView()
    private var home: UIHostingController<HomeView>!, controls: UIHostingController<BrowserBar>!, notice: UIHostingController<PageNotice>!
    private weak var shown: WKWebView?
    /// Files that arrived before the introduction was read.
    private var received: (Bool, FileItem?) = (false, nil)
    private var barHeight = (open: CGFloat(118), small: CGFloat(44))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.page
        tabs = TabStore(browser: self)
        home = UIHostingController(rootView: HomeView(browser: self))
        controls = UIHostingController(rootView: BrowserBar(browser: self, tabs: tabs, model: bar))
        controls.sizingOptions = .intrinsicContentSize
        controls.safeAreaRegions = []
        controls.view.backgroundColor = .clear
        notice = UIHostingController(rootView: PageNotice(tabs: tabs))
        pages.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pages)
        for part in [notice, home, controls] as [UIViewController] {
            addChild(part)
            part.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part.view)
            part.didMove(toParent: self)
        }
        for part in [pages, notice.view!, home.view!] {
            NSLayoutConstraint.activate([part.topAnchor.constraint(equalTo: view.topAnchor), part.bottomAnchor.constraint(equalTo: view.bottomAnchor), part.leadingAnchor.constraint(equalTo: view.leadingAnchor), part.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        }
        NSLayoutConstraint.activate([controls.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), controls.view.trailingAnchor.constraint(equalTo: view.trailingAnchor), controls.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        // Feeds such as Shorts scroll inside the page, where the web view's own scrolling cannot see it.
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        drag.cancelsTouchesInView = false
        drag.delegate = self
        pages.addGestureRecognizer(drag)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tabs.rest(keeping: 0) } }
        showCurrent()
        #if SUKUT_CHECKS
        Task { await Checks.run(self) }
        #endif
        #if DEBUG
        Showcase.run(self)
        #endif
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if !SUKUT_CHECKS
        guard !Preferences.shared.introSeen, presentedViewController == nil else { return }
        var step = 0
        #if DEBUG
        step = Int(Showcase.value("step") ?? "") ?? 0
        #endif
        let intro = UIHostingController(rootView: IntroView(step: step) { [weak self] in
            self?.dismiss(animated: true) {
                guard let self, self.received.0 else { return }
                self.received.0 = false
                self.showFiles(self.received.1)
            }
        })
        intro.modalPresentationStyle = .fullScreen
        present(intro, animated: false)
        #endif
    }
    override var childForStatusBarStyle: UIViewController? { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard let tabs, !tabs.current.showsHome, tabs.current.problem == nil, let dark = tabs.current.darkPage else { return .default }
        return dark ? .lightContent : .darkContent
    }
    override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); layoutPage() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bar.compact = traitCollection.verticalSizeClass == .compact
        bar.bottom = view.safeAreaInsets.bottom
        bar.sides = max(view.safeAreaInsets.left, view.safeAreaInsets.right)
        layoutPage()
    }

    // MARK: What is on screen

    /// Shows the current tab: Home, or its page. Every other page is paused.
    func showCurrent() {
        guard isViewLoaded, home != nil else { return }
        if let panel = presentedViewController as? PanelController, panel.shownTab !== tabs.current { panel.dismiss(animated: true) }
        let tab = tabs.current
        for other in tabs.tabs where other !== tab { other.setHidden(true) }
        home.view.isHidden = !tab.showsHome
        bar.small = false
        if tab.showsHome {
            tab.setHidden(true)
            shown?.isHidden = true
        } else {
            let web = tab.page().web
            if web.superview !== pages {
                pages.addSubview(web)
            }
            for other in pages.subviews where other !== web { other.isHidden = true }
            web.isHidden = tab.problem != nil  // also hides it from VoiceOver
            shown = web
            tab.setHidden(false)
        }
        notice.view.isHidden = tab.showsHome || tab.problem == nil
        setNeedsStatusBarAppearanceUpdate()
        view.setNeedsLayout()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
    func refreshNotice() {
        guard isViewLoaded, home != nil else { return }
        let tab = tabs.current
        notice.view.isHidden = tab.showsHome || tab.problem == nil
        if !tab.showsHome, let web = tab.live?.web, web === shown { web.isHidden = tab.problem != nil }
        setNeedsStatusBarAppearanceUpdate()
    }

    func showHome() { keepPicture(); tabs.current.showsHome = true; showCurrent() }
    func returnToPage() { guard tabs.current.hasPage else { return }; tabs.current.showsHome = false; showCurrent() }
    func open(_ address: String) { if let url = URL(string: address) { open(url) } }
    func open(_ url: URL) { tabs.current.load(url); showCurrent(); refreshNotice() }
    func openInNewTab(_ url: URL, behind: Bool = false) {
        keepPicture()
        let tab = tabs.add(after: tabs.current, select: !behind)
        tab.load(url)
        if behind { tab.setHidden(true); tabs.restIfNeeded() } else { showCurrent() }
    }
    func goBack() {
        let tab = tabs.current
        guard !tab.showsHome, !tab.returnFromProblem() else { return }
        if tab.canGoBack { tab.forgetProblem(); web.goBack() } else { showHome() }
    }
    func goForward() { if tabs.current.showsHome { returnToPage() } else { web.goForward() } }
    func reload() { tabs.current.reload(); refreshNotice() }
    func pausePages() { tabs.current.live?.web.pauseAllMediaPlayback(completionHandler: nil) }

    /// A small picture of the page for the tab overview. It stays in memory.
    func keepPicture(then done: (() -> Void)? = nil) {
        let tab = tabs.current
        guard !tab.showsHome, let web = tab.live?.web, web.window != nil else { done?(); return }
        guard tab.problem == nil else { tab.picture = nil; done?(); return }  // the page before it would be the wrong picture
        let settings = WKSnapshotConfiguration()
        settings.snapshotWidth = 260
        settings.afterScreenUpdates = false
        web.takeSnapshot(with: settings) { image, _ in if let image { tab.picture = image }; done?() }
    }

    // MARK: The glass bar

    func barMeasured(_ height: CGFloat) {
        if bar.small { if abs(barHeight.small - height) > 0.5 { barHeight.small = height; layoutPage() } } else if abs(barHeight.open - height) > 0.5 { barHeight.open = height; layoutPage() }
    }
    func setSmall(_ small: Bool) {
        guard bar.small != small, !tabs.current.showsHome, !UIAccessibility.isVoiceOverRunning || !small else { return }
        bar.small = small
        tabs.current.lookAtTop()
        layoutPage()
    }
    /// The page fills the screen. These insets tell it which parts the bars cover, so its own bottom bar stays visible.
    private func layoutPage() {
        guard home != nil else { return }
        let height = bar.small ? barHeight.small : barHeight.open, safe = view.safeAreaInsets
        home.additionalSafeAreaInsets.bottom = max(0, barHeight.open - safe.bottom)
        notice.additionalSafeAreaInsets.bottom = max(0, barHeight.open - safe.bottom)
        guard let web = shown else { return }
        // Sideways, the page stays clear of the camera and the strips beside it take its color.
        let place = pages.bounds.inset(by: UIEdgeInsets(top: 0, left: safe.left, bottom: 0, right: safe.right))
        if web.frame != place { web.frame = place }
        colorPage()
        let now = UIEdgeInsets(top: safe.top, left: 0, bottom: height, right: 0)
        if web.obscuredContentInsets != now {
            web.scrollView.contentInsetAdjustmentBehavior = .never
            web.setMinimumViewportInset(UIEdgeInsets(top: safe.top, left: 0, bottom: min(barHeight.small, barHeight.open), right: 0), maximumViewportInset: UIEdgeInsets(top: safe.top, left: 0, bottom: max(barHeight.open, barHeight.small), right: 0))
            web.obscuredContentInsets = now
            // Without this, a page starts under the clock after a reload and jumps when the bars change.
            web.scrollView.contentInset = now
            web.scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: safe.top, left: 0, bottom: height, right: 0)
        }
    }
    /// The area around the page and the clock above it follow the page's color.
    func colorPage() {
        pages.backgroundColor = shown?.underPageBackgroundColor ?? Theme.page
        setNeedsStatusBarAppearanceUpdate()
    }
    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        let move = drag.translation(in: view)
        guard drag.state == .changed, abs(move.y) > 36, abs(move.y) > abs(move.x) * 1.5 else { return }
        setSmall(move.y < 0)
        tabs.current.lookAtTop()  // something else is behind the clock now
        drag.setTranslation(.zero, in: view)
    }
    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: Sheets

    func showSukut() {
        let tab = tabs.current
        presentSheet(SukutPanel(sukut: sukut, sound: { tab.showsHome ? (Sukut.shared.isOn ? .idle : .off) : tab.state }, work: { tab.live?.filter.workPer20ms ?? 0 }, page: tab.showsHome ? nil : tab, browser: self))
    }
    private func presentSheet(_ panel: SukutPanel) {
        let sheet = PanelController(panel)
        sheet.shownTab = tabs.current
        sheet.sheetPresentationController?.sourceView = controls.view
        present(sheet, animated: true)
    }
    func showTabs() {
        keepPicture { [weak self] in
            guard let self else { return }
            let screen = UIHostingController(rootView: TabsView(browser: self, tabs: self.tabs))
            screen.modalPresentationStyle = .fullScreen
            screen.modalTransitionStyle = .crossDissolve
            self.present(screen, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
    func editAddress() {
        let tab = tabs.current
        let screen = UIHostingController(rootView: AddressView(browser: self, start: tab.showsHome ? "" : tab.url?.absoluteString ?? ""))
        screen.modalPresentationStyle = .overFullScreen
        screen.modalTransitionStyle = .crossDissolve
        screen.view.backgroundColor = .clear
        present(screen, animated: !UIAccessibility.isReduceMotionEnabled)
    }
    func share(from place: CGRect? = nil) {
        guard let url = tabs.current.url else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = controls.view
        present(sheet, animated: true)
    }
    func setAdBlocking(_ on: Bool) {
        changeAds { $0.setBlocking(on, on: tabs.current.url) }
        refreshNotice()
    }
    /// Every open page of the websites concerned loads again, because the rules apply while a page loads.
    func changeAds(_ change: (AdBlocker) -> Void) {
        let ads = AdRules.shared, open = tabs.tabs.filter { $0.live != nil && $0.hasPage }, before = open.map { ads.isBlocking(on: $0.url) }
        change(ads)
        for (tab, was) in zip(open, before) where was != ads.isBlocking(on: tab.url) { tab.reload() }
    }

    // MARK: The person's own videos

    @discardableResult func openGallery() -> GalleryController {
        let gallery = GalleryController(), navigation = UINavigationController(rootViewController: gallery)
        navigation.modalPresentationStyle = .fullScreen
        pausePages()
        present(navigation, animated: true)
        return gallery
    }
    func chooseFile() {
        pausePages()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.movie, .audio], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }
    func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        whenFree { [weak self] in self?.present(VideoController(source: .file(url)), animated: true) }
    }
    /// Presents once the screen before it has closed. Two at the same time would lose the second.
    private func whenFree(tries: Int = 40, _ action: @escaping () -> Void) {
        if presentedViewController == nil || tries == 0 { return action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.whenFree(tries: tries - 1, action) }
    }
    /// Screens with something the person was doing. An address or a website that is being typed is one, too.
    private static func stays(_ screen: UIViewController) -> Bool {
        screen is FilesController || screen is VideoController || (screen as? UINavigationController)?.viewControllers.first is GalleryController
            || screen is UIHostingController<AddressView> || String(describing: type(of: screen)).hasPrefix("PresentationHostingController")
    }
    /// The page "Filter a file", with one of its files open if there is one.
    func showFiles(_ item: FileItem? = nil, tries: Int = 40) {
        pausePages()
        // Over a video or the Gallery it opens on top, so nothing the person was doing is lost. Smaller sheets close first.
        var base: UIViewController = self
        while let next = base.presentedViewController, !(base is FilesController), !next.isBeingDismissed, Self.stays(next) { base = next }
        (base as? VideoController)?.video.player.pause()
        let show = { [weak base] in
            guard let base else { return }
            if let files = base as? FilesController { return files.show(item) }
            let files = FilesController()
            files.show(item)
            base.present(files, animated: true)
        }
        // A sheet that is closing by itself is waited for: closing it again would close the page below it.
        if base.presentedViewController?.isBeingDismissed == true, tries > 0 {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.showFiles(item, tries: tries - 1) }
        }
        // Videos that are being picked for the list stay picked. The new file waits below.
        let above = base.presentedViewController
        let picking = base is FilesController && (above is UIDocumentPickerViewController || ((above as? UINavigationController)?.viewControllers.first as? GalleryController)?.hasPicked == true)
        if base.presentedViewController == nil || picking { show() } else { base.dismiss(animated: false, completion: show) }
    }
    /// Videos and recordings that another app hands over. iOS puts a copy into Sukut's inbox, which moves to the
    /// temporary folder and is deleted when the file leaves the list.
    func receive(_ urls: [URL]) {
        let files = FileManager.default
        // iOS also offers Sukut in Sukut's own share sheet. Such a copy is already in the list.
        func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1 }
        let copies = FilesController.handsOver ? FileList.shared.items.compactMap(\.copy).map(size) : []
        let urls = urls.filter { url in
            guard Inbox.has(url), copies.contains(size(url)) else { return true }
            try? files.removeItem(at: url)
            return false
        }
        let places = urls.filter(\.isFileURL).compactMap { url -> URL? in
            let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true), place = folder.appendingPathComponent(url.lastPathComponent)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                if Inbox.has(url) { try files.moveItem(at: url, to: place) } else { try files.copyItem(at: url, to: place) }
                return place
            } catch {
                try? files.removeItem(at: folder)
                return nil
            }
        }
        if places.count < urls.count {
            let one = urls.count - places.count == 1
            let alert = UIAlertController(title: one ? L("Couldn’t receive the file", "تعذّر استلام الملف") : L("Some files couldn’t be received", "تعذّر استلام بعض الملفات"),
                                          message: L("Try sharing again. If that doesn’t help, check the free space on this iPhone.", "حاول المشاركة مرة أخرى. إذا لم ينجح ذلك، فتحقّق من المساحة الفارغة في هذا الـ iPhone."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: L("OK", "حسنًا"), style: .default))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                var top: UIViewController? = self
                while let next = top?.presentedViewController { top = next }
                top?.present(alert, animated: true)
            }
        }
        guard !places.isEmpty else { return }
        let new = FileList.shared.add(places.map { .file($0) }), item = new.count == 1 ? new.first : nil
        if Preferences.shared.introSeen { showFiles(item) } else { received = (true, item) }
    }
    func showSettings() { present(UIHostingController(rootView: SettingsView(browser: self)), animated: true) }
}

/// What the bar needs to know about the space around it.
@MainActor @Observable final class BarModel {
    var small = false
    var compact = false
    var bottom: CGFloat = 0
    var sides: CGFloat = 0
}
