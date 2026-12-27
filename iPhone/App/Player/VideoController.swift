import AVKit
import SwiftUI

final class VideoController: UIHostingController<PlayerScreen> {
    typealias Source = VideoModel.Source
    let model: VideoModel
    var video: SukutVideo { model.video }
    var problem: String? { model.problem }

    init(source: Source) {
        model = VideoModel(source: source)
        super.init(rootView: PlayerScreen(model: model))
        modalPresentationStyle = .fullScreen
        rootView.close = { [weak self] in self?.leave() }
        rootView.showSukut = { [weak self] in self?.showSukut() }
        rootView.offerCopy = { [weak self] in self?.withoutPanel { self?.offer() } }
        rootView.save = { [weak self] in self?.withoutPanel { self?.save() } }
        model.onSaved = { [weak self] in self?.offer() }
    }
    @MainActor required dynamic init?(coder: NSCoder) { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        model.load()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { model.close() }
    }

    func showSukut() {
        guard presentedViewController == nil, model.problem == nil else { return }
        let sheet = PanelController(SukutPanel(sukut: .shared, sound: { [model] in model.state }, work: { [model] in model.video.workPer20ms }))
        present(sheet, animated: true)
    }

    /// The video stays usable above the open control, so its buttons close the control first.
    private func withoutPanel(_ next: @escaping () -> Void) {
        if let panel = presentedViewController as? PanelController { panel.dismiss(animated: true, completion: next) } else { next() }
    }
    private func leave() {
        if presentedViewController is PanelController { return withoutPanel { [weak self] in self?.leave() } }
        guard presentedViewController == nil else { return }
        guard model.saving != nil else {
            guard model.copy != nil else { return dismiss(animated: true) }
            return ask(L("Close without saving the copy?", "هل تريد الإغلاق دون حفظ النسخة؟"), L("Delete and close", "حذف وإغلاق")) { [weak self] in self?.dismiss(animated: true) }
        }
        let alert = UIAlertController(title: L("Stop saving the copy?", "هل تريد إيقاف حفظ النسخة؟"),
                                      message: L("The copy will be deleted. Your original will stay as it is.", "ستُحذف النسخة ويبقى الملف الأصلي كما هو."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("Keep saving", "متابعة الحفظ"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("Stop and close", "إيقاف وإغلاق"), style: .destructive) { [weak self] _ in
            self?.model.cancelSave()
            self?.dismiss(animated: true)
        })
        present(alert, animated: true)
    }

    /// Before a finished copy that was not saved is deleted.
    private func ask(_ title: String, _ delete: String, _ action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: L("The copy will be deleted. Your original will stay as it is.", "ستُحذف النسخة ويبقى الملف الأصلي كما هو."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("Save or share the copy", "حفظ النسخة أو مشاركتها"), style: .default) { [weak self] _ in DispatchQueue.main.async { self?.offer() } })
        alert.addAction(UIAlertAction(title: delete, style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: L("Cancel", "إلغاء"), style: .cancel))
        present(alert, animated: true)
    }
    /// The sound was changed since the last copy.
    private func save() {
        guard model.copy != nil else { return model.save() }
        ask(L("Replace the copy you haven’t saved?", "هل تريد استبدال نسخة لم تحفظها؟"), L("Replace", "استبدال")) { [weak self] in self?.model.save() }
    }

    /// If a sheet, full screen or another app is in front, leave the finished copy on the share button.
    private func offer() {
        guard let place = model.copy, presentedViewController == nil, !isBeingDismissed,
              view.window?.windowScene?.activationState == .foregroundActive else { return }
        let sheet = UIActivityViewController(activityItems: [place], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.completionWithItemsHandler = { [weak model] type, done, _, error in model?.shared(type, done: done, error: error) }
        present(sheet, animated: true)
    }
}

/// Changing the layout keeps the same AVPlayerViewController, including its transport controls and PiP.
struct PlayerScreen: View {
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var type
    let model: VideoModel
    var close: () -> Void = {}, showSukut: () -> Void = {}, offerCopy: () -> Void = {}, save: () -> Void = {}
    private var sideways: Bool { height == .compact }

    var body: some View {
        let layout = sideways ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if !sideways {
                ZStack {
                    Text(model.title).font(.headline).lineLimit(1).truncationMode(.middle).dynamicTypeSize(...DynamicTypeSize.xxxLarge).padding(.horizontal, 58)
                    HStack { closeButton; Spacer(); saveButton }
                }.padding(.horizontal, 16).padding(.top, 6)
            }
            picture
            if sideways {
                VStack(spacing: 14) {
                    closeButton
                    Spacer(minLength: 0)
                    saveButton
                    if model.ready && model.problem == nil { sukutButton }
                }.padding(.vertical, 14).padding(.trailing, 6)
            } else if model.ready && model.problem == nil {
                sukutBar.padding(.horizontal, 18).padding(.bottom, 8)
            }
        }
        .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).environment(\.colorScheme, .dark)
        .alert(L("The copy was not saved", "لم تُحفظ النسخة"), isPresented: Binding(get: { model.saveProblem != nil }, set: { if !$0 { model.forgetSaveProblem() } })) {
            Button(L("OK", "حسنًا")) {}
        } message: { Text(model.saveProblem ?? "") }
    }

    @ViewBuilder private var picture: some View {
        ZStack {
            if let problem = model.problem {
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(Color.caution).accessibilityHidden(true)
                        Text(problem).accessibilityIdentifier("player-problem")
                    }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
                }.defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
            } else if model.ready {
                PlayerSurface(player: model.video.player)
            } else {
                VStack(spacing: 14) {
                    if let part = model.fetching {
                        ProgressView(value: part).frame(maxWidth: 200)
                        Text(L("Loading from iCloud…", "جارٍ التحميل من iCloud…") + " " + percent(part))
                    } else {
                        ProgressView()
                        Text(L("Opening…", "جارٍ الفتح…"))
                    }
                }.font(.subheadline).multilineTextAlignment(.center).padding().foregroundStyle(Color.detail).tint(.sukut)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func percent(_ value: Double) -> String {
        isolated(value.formatted(.percent.precision(.fractionLength(0))))
    }

    private var closeButton: some View {
        Button(action: close) { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(L("Close video", "إغلاق الفيديو")).accessibilityIdentifier("close-player")
    }

    @ViewBuilder private var saveButton: some View {
        if let part = model.saving {
            Button { model.cancelSave() } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 3)
                    Circle().trim(from: 0, to: max(0.02, part)).stroke(Color.sukut, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill").font(.system(size: 11))
                }.frame(width: 26, height: 26).frame(width: 44, height: 44).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).disabled(model.cancelling)
            .accessibilityLabel(L("Cancel saving", "إلغاء الحفظ")).accessibilityValue(percent(part)).accessibilityIdentifier("cancel-copy")
        } else if model.copyFits {
            Button(action: offerCopy) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44).contentShape(.circle) }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(L("Save or share the copy", "حفظ النسخة أو مشاركتها")).accessibilityIdentifier("share-copy")
        } else if model.canSave {
            Button(action: save) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(L("Save filtered copy", "حفظ نسخة مُرشّحة")).accessibilityIdentifier("save-copy")
        }
    }

    private var tint: Color? {
        switch model.state {
        case .off, .silent: nil
        case .protected, .unfiltered: Color.caution.fixed(.dark)
        default: Sukut.shared.mode.color.fixed(.dark)
        }
    }

    private var detail: String {
        if model.cancelling { return L("Cancelling…", "جارٍ الإلغاء…") }
        if let part = model.saving { return L("Preparing copy…", "جارٍ إعداد النسخة…") + " " + percent(part) }
        if model.copyFits { return L("Copy ready to share", "النسخة جاهزة للمشاركة") }
        if model.completed { return L("Copy shared", "تمت مشاركة النسخة") }
        switch model.state {
        case .silent: return L("This video has no sound.", "لا صوت في هذا الفيديو.")
        case .off: return L("Original sound", "الصوت الأصلي")
        case .protected, .unfiltered: return L("Sound stays muted", "يبقى الصوت مكتومًا")
        default: return Sukut.shared.mode.title
        }
    }

    private func glyph(size: CGFloat) -> some View {
        Group {
            if model.state == .silent {
                Image(systemName: "speaker.slash.fill").font(.system(size: 18))
            } else {
                SukutGlyph(state: model.state, sukut: .shared, size: size)
            }
        }.foregroundStyle(tint == nil ? Color.white : Color.ink.fixed(.dark)).frame(width: size, height: size)
    }

    private var sukutButton: some View {
        Button(action: showSukut) { glyph(size: 50).contentShape(.circle) }
            .buttonStyle(.plain).glassEffect(.regular.tint(tint).interactive(), in: .circle)
            .accessibilityLabel(L("Sukut", "سُكوت")).accessibilityValue(model.state.title + ", " + detail)
            .accessibilityIdentifier("sukut-button")
    }

    private var sukutBar: some View {
        Button(action: showSukut) {
            HStack(spacing: 12) {
                glyph(size: 44).background(tint ?? .white.opacity(0.14), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.state.title).font(.subheadline.weight(.semibold))
                    if !type.isAccessibilitySize || model.saving != nil || model.copy != nil {
                        Text(detail).font(.footnote).foregroundStyle(Color.detail)
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.detail).accessibilityHidden(true)
            }.padding(.leading, 7).padding(.trailing, 20).padding(.vertical, 7).contentShape(.rect(cornerRadius: 30))
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 30))
        .accessibilityLabel(L("Sukut", "سُكوت")).accessibilityValue(model.state.title + ", " + detail)
        .accessibilityHint(L("Opens the sound controls", "يفتح أدوات الصوت")).accessibilityIdentifier("sukut-button")
    }
}

private struct PlayerSurface: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let screen = AVPlayerViewController()
        screen.player = player
        screen.allowsPictureInPicturePlayback = true
        screen.canStartPictureInPictureAutomaticallyFromInline = true
        screen.delegate = context.coordinator
        return screen
    }
    func updateUIViewController(_ screen: AVPlayerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ playerViewController: AVPlayerViewController) -> Bool { false }
        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            completionHandler(playerViewController.viewIfLoaded?.window != nil)
        }
    }
}
