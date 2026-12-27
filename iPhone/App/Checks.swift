#if SUKUT_CHECKS
import Photos
import AVFoundation
import UIKit
import WebKit

// Automated checks for scripts/test-simulator.sh, built only with SUKUT_CHECKS.
//   -case <name> [-kind <page kind>] [-off YES] [-seconds 10]
@MainActor enum Checks {
    static func option(_ name: String) -> String? {
        let all = ProcessInfo.processInfo.arguments
        guard let i = all.firstIndex(of: name), i + 1 < all.count else { return nil }
        return all[i + 1]
    }
    static func say(_ text: String) { print("SUKUT " + text); fflush(stdout) }

    static func prepare(_ configuration: WKWebViewConfiguration) {
        guard option("-case") != nil, let url = Bundle.main.url(forResource: "check", withExtension: "js"), let script = try? String(contentsOf: url, encoding: .utf8) else { return }
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
    }

    static func run(_ browser: BrowserController) async {
        guard let name = option("-case") else { return }
        let kind = option("-kind") ?? name, seconds = Double(option("-seconds") ?? "") ?? 10
        Task { try? await Task.sleep(for: .seconds(name == "gallery" ? 90 : 70)); say("RESULT {\"case\":\"\(name)\",\"stopped\":\"time limit\"}"); exit(3) }
        if name.hasPrefix("home") { try? await Task.sleep(for: .seconds(6)); say("RESULT {\"case\":\"\(name)\",\"shown\":true}"); exit(0) }
        if name == "gallery" || name.hasPrefix("video-") { return await checkVideo(browser, name) }
        if name.hasPrefix("ads") { return await checkAds(browser, name) }
        var states: [String] = []
        let show = browser.filter.onState
        browser.filter.onState = { state in if states.last != state.rawValue { states.append(state.rawValue) }; show?(state) }
        if option("-off") != nil { browser.filter.setOn(false) }
        browser.open("http://127.0.0.1:8765/index.html?kind=\(kind)")
        try? await Task.sleep(for: .seconds(2.5))
        let place = kind == "frame" ? "document.querySelector('iframe').contentWindow" : "window"
        for _ in 0..<40 { // the page and its checks may still be loading
            if (try? await browser.web.evaluateJavaScript("typeof \(place).__check")) as? String == "function" { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        let script = option("-off") != nil
            ? "const v = document.querySelector('video,audio'); if (v) await v.play(); await new Promise(r => setTimeout(r, seconds * 1000)); return JSON.stringify({ at: v && v.currentTime, muted: v && __sukut.reallyMuted(v) })"
            : "return JSON.stringify(await \(place).__check(kind))"
        do {
            let result = try await browser.web.callAsyncJavaScript(script, arguments: ["kind": kind, "seconds": seconds], contentWorld: .page) as? String
            say("RESULT {\"case\":\"\(name)\",\"states\":\"\(states.joined(separator: " "))\",\"work\":\(String(format: "%.2f", browser.filter.workPer20ms)),\"result\":\(result ?? "null")}")
        } catch {
            say("RESULT {\"case\":\"\(name)\",\"stopped\":\"\((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)\"}")
        }
        exit(0)
    }

    /// The person's own videos: a clip opened directly, or the first one in Photos through the real screens.
    static func checkVideo(_ browser: BrowserController, _ name: String) async {
        var video = SukutVideo(engineFolder: Bundle.main.resourceURL!.appendingPathComponent("engine").path), asset: AVAsset?, kind = String(name.dropFirst(6))
        var screen: VideoController?
        if name == "gallery" {
            let gallery = browser.openGallery()
            for _ in 0..<40 where gallery.videos.count == 0 { try? await Task.sleep(for: .milliseconds(250)) }
            say("NOTE \(gallery.videos.count) videos in Photos")
            guard gallery.videos.count > 0 else { say("RESULT {\"case\":\"gallery\",\"stopped\":\"no videos\"}"); exit(1) }
            try? await Task.sleep(for: .seconds(4))  // the grid loads its pictures
            // Other videos may be in Photos too. The measured tones are only in this one.
            let index = (0..<gallery.videos.count).first { PHAssetResource.assetResources(for: gallery.videos[$0]).contains { $0.originalFilename.lowercased() == "phone.mov" } } ?? 0
            let shown = gallery.play(index)
            for _ in 0..<60 where shown.video.state == .empty && shown.problem == nil { try? await Task.sleep(for: .milliseconds(250)) }
            if let problem = shown.problem { say("RESULT {\"case\":\"gallery\",\"stopped\":\"\(problem)\"}"); exit(1) }
            try? await Task.sleep(for: .seconds(5))
            video = shown.video
            screen = shown
            kind = "phone"
        } else {
            let folder = Bundle.main.resourceURL!.appendingPathComponent("videos"), file = kind == "slow" ? "phone.mov" : kind == "broken" ? "make-clips.sh" : (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first { $0.hasPrefix(kind + ".") } ?? kind
            asset = AVURLAsset(url: folder.appendingPathComponent(file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        }
        let result: String = await withCheckedContinuation { go in SukutCheckVideo(video, kind, asset) { go.resume(returning: $0) } }
        say("RESULT {\"case\":\"\(name)\",\"result\":\(result)}")
        withExtendedLifetime((video, screen)) {}
        exit(0)
    }

    static func checkAds(_ browser: BrowserController, _ name: String) async {
        let site = URL(string: "http://127.0.0.1:8765/ads.html")!, answer = "{\"videoDetails\":{\"title\":\"x\"},\"adPlacements\":[1],\"playerAds\":[1],\"adSlots\":[1]}"
        browser.ads.setBlocking(name != "ads-off", on: site)
        browser.open(site.absoluteString)
        if name == "ads-video" {
            browser.web.loadHTMLString("<!doctype html><p id=normal>Video</p><ytm-promoted-video-renderer id=promoted style='display:block'>Ad</ytm-promoted-video-renderer><script>var ytInitialPlayerResponse = \(answer);</script>", baseURL: URL(string: "https://m.youtube.com/"))
        }
        try? await Task.sleep(for: .seconds(3))
        do {
            let result = try await browser.web.callAsyncJavaScript("return JSON.stringify(await __ads(kind, answer))", arguments: ["kind": name, "answer": answer], contentWorld: .page) as? String
            say("RESULT {\"case\":\"\(name)\",\"ready\":\(browser.ads.isReady),\"result\":\(result ?? "null")}")
        } catch { say("RESULT {\"case\":\"\(name)\",\"stopped\":\"\((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)\"}") }
        browser.ads.setBlocking(true, on: site)
        exit(0)
    }
}
#endif
