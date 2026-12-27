import AVFoundation
import XCTest

/// The player, opened with the clips in Tests/videos and Tests/pages. No permission prompts are answered here.
final class VideoTaps: Taps {
    private var save: XCUIElement { app.buttons["save-copy"] }
    private var close: XCUIElement { app.buttons["close-player"] }

    private func open(_ fixture: String, extra: [String] = []) {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        start(["-show", "player", "-wait", "0.5", "-file", tests.appendingPathComponent(fixture).path,
               "-startsOn", "YES", "-mode", "music"] + extra)
        wait(close)
    }

    private func expectState(_ text: String, line: UInt = #line) {
        until(text, 8, line: line) { self.sukut.exists && (self.sukut.value as? String)?.contains(text) == true }
    }

    func testGalleryRoundTrip() {
        start(["-show", "gallery", "-wait", "0.5", "-startsOn", "YES"])
        let first = app.collectionViews.cells.firstMatch
        wait(first)
        XCTAssertFalse(first.label.isEmpty)
        XCTAssertLessThan(first.frame.width, app.frame.width / 2.5, "the grid has fewer than three columns")
        picture("video-grid")
        first.tap()
        wait(close)
        wait(sukut)
        picture("video-gallery-playing")
        close.tap()
        wait(first)
        app.buttons["close-gallery"].tap()
        wait(app.buttons["home-gallery"])
    }

    func testPlayerSwitchWhilePlaying() {
        open("videos/phone.mov")
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        picture("video-portrait")
        sukut.tap()
        let label = T("Sukut", "سُكوت")
        let power = app.switches[label].exists ? app.switches[label] :
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'sukut-button'", label)).firstMatch
        wait(power)
        power.tap()
        expectState(T("Sukut is off", "سُكوت متوقّف"))
        picture("video-off")
        power.tap()
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        app.buttons[T("Strict", "صارم")].tap()
        expectState(T("Strict", "صارم"))
        app.buttons[T("Music Filter", "مرشّح الموسيقى")].tap()
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'close-player'", T("Close", "إغلاق"))).firstMatch.tap()
        // The video's own button also works while the control is open.
        sukut.tap()
        wait(power)
        close.tap()
        until("the player is closed") { !close.exists }
    }

    func testSilentAndBroken() {
        open("videos/no-sound.mp4")
        expectState(T("No sound here", "لا صوت هنا"))
        XCTAssertFalse(save.exists && save.isEnabled)
        picture("video-silent")
        close.tap()
        open("videos/make-clips.sh")
        wait(app.staticTexts["player-problem"])
        XCTAssertFalse(save.exists && save.isEnabled)
        picture("video-broken")
        close.tap()
    }

    func testWideAndLandscape() {
        open("pages/video.mp4")
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        picture("video-wide")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        until("rotated") { self.app.frame.width > self.app.frame.height && self.sukut.isHittable }
        until("both buttons are there") { self.close.isHittable && self.save.isHittable }
        picture("video-sideways")
        close.tap()
    }

    func testSoundCopy() {
        open("pages/tone.mp3")
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        picture("video-sound")
        save.tap()
        let stop = app.buttons["cancel-copy"]
        let files = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Save to Files", "حفظ في")).firstMatch
        // This sound is so short that its copy can be ready before the button is seen. testStopSaveAndRetry covers the button.
        until("saving, or already saved") { stop.exists || files.exists }
        picture("video-preparing")
        until("export finished", 35) { !stop.exists }
        picture("video-audio-share")
        wait(files)
        until("the share sheet is at rest") { files.isHittable }
        let again = app.buttons["share-copy"]
        for _ in 1...3 where !again.isHittable {  // on a busy Mac iOS misses a swipe now and then
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            _ = again.waitForExistence(timeout: 3); sleep(1)
        }
        picture("video-copy-again")
        until("the copy is still there") { again.isHittable }
        // With another mode the copy no longer sounds like the video. A new one asks before it takes its place.
        let closePanel = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'close-player'", T("Close", "إغلاق"))).firstMatch
        sukut.tap(); wait(app.buttons[T("Strict", "صارم")]); app.buttons[T("Strict", "صارم")].tap(); closePanel.tap()
        until("a new copy can be made") { self.save.isHittable && !again.exists }
        save.tap()
        wait(app.alerts.buttons[T("Replace", "استبدال")])
        picture("video-copy-replace")
        app.alerts.buttons[T("Cancel", "إلغاء")].tap()
        sukut.tap(); wait(app.buttons[T("Music Filter", "مرشّح الموسيقى")]); app.buttons[T("Music Filter", "مرشّح الموسيقى")].tap(); closePanel.tap()
        until("the copy fits again") { again.isHittable }
        // Closing asks first, and the copy can still be passed on from there.
        close.tap()
        let delete = app.buttons[T("Delete and close", "حذف وإغلاق")].firstMatch
        wait(delete)
        picture("video-close-copy")
        app.alerts.buttons[T("Save or share the copy", "حفظ النسخة أو مشاركتها")].firstMatch.tap()
        wait(files)
        until("the share sheet is at rest again") { files.isHittable }
        // Saved to Files, the copy has done its work.
        files.tap()
        let keep = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "حفظ"])).firstMatch
        wait(keep, 12); sleep(1); keep.tap()
        let replace = app.buttons.matching(NSPredicate(format: "label IN %@", ["Replace", "استبدال"])).firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        until("a new copy can be made") { self.save.isHittable && !again.exists }
        picture("video-copy-saved")
        close.tap()
        wait(app.buttons["home-gallery"])
    }

    func testNativeControls() {
        open("pages/video.mp4")
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        picture("video-transport")
        let expand = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'full screen' OR label CONTAINS 'ملء الشاشة'")).firstMatch
        if expand.exists {
            expand.tap()
            until("full screen") { !self.close.isHittable }
            picture("video-fullscreen")
            app.swipeDown()
            until("inline controls restored") { self.close.isHittable }
        }
        close.tap()
    }

    /// Five times the same clip, so that saving takes long enough to be stopped.
    private func longClip() throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let clip = AVURLAsset(url: folder.appendingPathComponent("videos/steady.mp4")), all = AVMutableComposition()
        for _ in 0..<5 { try all.insertTimeRange(CMTimeRange(start: .zero, duration: clip.duration), of: clip, at: all.duration) }
        let place = URL(fileURLWithPath: "/tmp/sukut-steady-long.mov"), done = expectation(description: "long clip")
        try? FileManager.default.removeItem(at: place)
        let writer = try XCTUnwrap(AVAssetExportSession(asset: all, presetName: AVAssetExportPresetPassthrough))
        writer.outputURL = place
        writer.outputFileType = .mov
        writer.exportAsynchronously { done.fulfill() }
        wait(for: [done], timeout: 60)
        XCTAssertEqual(writer.status, .completed)
        return place.path
    }
    func testStopSaveAndRetry() throws {
        start(["-show", "player", "-file", try longClip()])
        wait(close, 15)
        wait(save)
        save.tap()
        let cancel = app.buttons["cancel-copy"]
        wait(cancel)
        cancel.tap()
        until("saving has stopped", 3) { !cancel.exists && self.save.isHittable }
        sleep(20)  // the whole copy takes about 12 s, so one that was not really stopped would be offered by now
        XCTAssertTrue(save.isHittable, "something was offered after stopping")
        XCTAssertFalse(cancel.exists)
        save.tap()
        wait(cancel)
        close.tap()
        let stop = app.buttons[T("Stop and close", "إيقاف وإغلاق")]
        wait(stop)
        picture("video-close-saving")
        stop.tap()
        wait(app.buttons["home-gallery"])
    }

    /// Home, then "Open a video", then a file in Files. "On My iPhone" must hold "sukut-sample.mov".
    func testOpenFromFiles() {
        start(["-startsOn", "YES", "-mode", "0"])
        let open = app.buttons["home-file"]
        showOnHome(open)
        open.tap()
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'sukut-sample'")).firstMatch
        if !file.waitForExistence(timeout: 6) {
            for name in [T("Browse", "تصفح"), T("On My iPhone", "على الـ iPhone")] {
                let place = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
                if place.waitForExistence(timeout: 4) { place.tap() }
            }
        }
        picture("files")
        wait(file)
        file.tap()
        wait(close)
        expectState(T("Music is being removed", "تُزال الموسيقى الآن"))
        picture("files-playing")
        close.tap()
        wait(app.buttons["home-gallery"])
    }
}
