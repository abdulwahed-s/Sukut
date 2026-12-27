import UIKit
import WebKit

/// Pages opening, failing, asking questions and trying to leave the app.
extension BrowserController: WKNavigationDelegate, WKUIDelegate {
    private func tab(_ web: WKWebView) -> BrowserTab? { tabs.tabs.first { $0.live?.web === web } }

    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = action.request.url, main = action.targetFrame?.isMainFrame ?? true
        guard ["http", "https", "about", "blob", "data", "javascript"].contains(url?.scheme?.lowercased() ?? "about") else {
            // Another app would play the original sound, so a page cannot open one by itself.
            if action.navigationType == .linkActivated, let url { askToLeave(for: url) }
            return .cancel
        }
        if main { await tab(web)?.live?.ads.prepare(for: url) }
        // "Allow" plus this number keeps links inside Sukut instead of opening the site's own app, where nothing is filtered.
        return WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow
    }
    func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let attachment = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        guard response.isForMainFrame, !response.canShowMIMEType || attachment else { return .allow }
        let alert = UIAlertController(title: L("Sukut doesn’t download files", "لا ينزّل سُكوت الملفات"), message: L("Open this link in Safari to download it.", "افتح هذا الرابط في سفاري لتنزيله."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("OK", "حسنًا"), style: .default))
        show(alert)
        return .cancel
    }
    func webView(_ web: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { tab(web)?.forgetProblem() }
    func webView(_ web: WKWebView, didCommit navigation: WKNavigation!) {
        tabs.tabs.first { $0.live?.web === web }?.pageArrived()
        if web === tabs.current.live?.web { setSmall(false) }
    }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(web, error) }
    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(web, error) }
    private func failed(_ web: WKWebView, _ error: Error) {
        guard let problem = PageProblem(error), let tab = tab(web) else { return }
        tab.failed(problem, at: (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL)
    }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        guard let tab = tab(web) else { return }
        if tab === tabs.current, !tab.showsHome { tab.stopped(); refreshNotice() } else { tab.sleep() }
    }

    // MARK: New windows and links

    func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let opener = tab(web) else { return nil }
        if let scheme = action.request.url?.scheme?.lowercased(), !["http", "https", "about", "blob"].contains(scheme) { return nil }
        keepPicture()
        let new = tabs.add(after: opener, select: false)
        new.showsHome = false
        let page = new.page(configuration)  // keeps the connection to the page that opened it, for sign-in windows
        tabs.select(new)
        return page.web
    }
    func webViewDidClose(_ web: WKWebView) { if let tab = tab(web) { tabs.close(tab) } }

    func webView(_ web: WKWebView, contextMenuConfigurationFor element: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
        guard let url = element.linkURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: L("Open", "فتح"), image: UIImage(systemName: "arrow.up.forward")) { _ in self?.open(url) },
                UIAction(title: L("Open in new tab", "فتح في تبويب جديد"), image: UIImage(systemName: "plus.square.on.square")) { _ in self?.openInNewTab(url, behind: true) },
                UIAction(title: L("Copy link", "نسخ الرابط"), image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.url = url },
                UIAction(title: L("Share…", "مشاركة…"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    guard let self else { return }
                    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    sheet.popoverPresentationController?.sourceView = self.view
                    self.show(sheet)
                }])
        })
    }
    private func askToLeave(for url: URL) {
        let alert = UIAlertController(title: L("Open another app?", "هل تريد فتح تطبيق آخر؟"), message: L("Sukut can’t filter sound in other apps.", "لا يستطيع سُكوت ترشيح الصوت في التطبيقات الأخرى."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("Stay in Sukut", "البقاء في سُكوت"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("Open", "فتح"), style: .default) { _ in UIApplication.shared.open(url) })
        show(alert)
    }

    // MARK: Questions from the page

    private func show(_ screen: UIViewController) {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        top.present(screen, animated: true)
    }
    /// Shows a page's question with the website's name, so that it cannot pass for Sukut's own.
    /// Only the page on screen may ask. After three questions the person can stop them on this website.
    private func ask<Answer: Sendable>(_ web: WKWebView, _ frame: WKFrameInfo, _ text: String, field: String? = nil, otherwise none: Answer, ok: @escaping (String?) -> Answer, cancel: Bool) async -> Answer {
        guard let tab = tab(web), tab === tabs.current, !tab.showsHome, !tab.silenced, viewIfLoaded?.window != nil else { return none }
        tab.questions += 1
        return await withCheckedContinuation { go in
            let answer = Once(none) { go.resume(returning: $0) }
            let alert = UIAlertController(title: frame.securityOrigin.host, message: text, preferredStyle: .alert)
            if let field { alert.addTextField { $0.text = field } }
            if cancel { alert.addAction(UIAlertAction(title: L("Cancel", "إلغاء"), style: .cancel) { _ in answer.give(none) }) }
            alert.addAction(UIAlertAction(title: L("OK", "حسنًا"), style: .default) { [weak alert] _ in answer.give(ok(alert?.textFields?.first?.text)) })
            if tab.questions > 3 { alert.addAction(UIAlertAction(title: L("Stop this page’s messages", "إيقاف رسائل هذه الصفحة"), style: .destructive) { [weak tab] _ in tab?.silenced = true; answer.give(none) }) }
            show(alert)
        }
    }
    func webView(_ web: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { await ask(web, frame, message, otherwise: (), ok: { _ in }, cancel: false) }
    func webView(_ web: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool { await ask(web, frame, message, otherwise: false, ok: { _ in true }, cancel: true) }
    func webView(_ web: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? { await ask(web, frame, prompt, field: defaultText ?? "", otherwise: nil, ok: { $0 }, cancel: true) }
    /// Live camera and microphone use would change the sound route that filtering needs.
    func webView(_ web: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

/// A page waits until its question is answered. This answers exactly once, also when the question
/// goes away without a tap, for example because another screen closed it.
private final class Once<Answer>: @unchecked Sendable {
    private var send: ((Answer) -> Void)?
    private let none: Answer
    init(_ none: Answer, _ send: @escaping (Answer) -> Void) { self.none = none; self.send = send }
    func give(_ answer: Answer) { let send = send; self.send = nil; send?(answer) }
    deinit { send?(none) }
}
