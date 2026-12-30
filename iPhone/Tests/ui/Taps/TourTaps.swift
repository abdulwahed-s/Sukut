import XCTest

/// The tour of a new installation. These need a Debug build, because they begin without any choices.
final class TourTaps: Taps {
    private var next: XCUIElement { app.buttons["intro-next"] }
    private var title: String { app.staticTexts["intro-title"].firstMatch.exists ? app.staticTexts["intro-title"].firstMatch.label : "" }
    private var apps: [String] { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'app-'")).allElementsBoundByIndex.map(\.identifier) }

    /// Nothing but "Continue", always at the same place and never disabled, leads to a complete Home.
    func testOnlyContinue() {
        startFresh()
        wait(next)
        let place = next.frame
        XCTAssertGreaterThanOrEqual(place.height, 44)
        XCTAssertTrue(next.isEnabled)
        var seen: [String] = []
        for page in 1...6 {
            XCTAssertTrue(next.isEnabled, "page \(page)")
            XCTAssertEqual(next.frame.midY, place.midY, accuracy: 1, "it moved on page \(page)")
            XCTAssertEqual(next.label, page == 6 ? T("Start", "ابدأ") : T("Continue", "متابعة"))
            seen.append(title)
            picture("tour-\(page)")
            next.tap()
            if page < 6 { until("page \(page + 1)", 3) { self.title != seen.last && !self.title.isEmpty } }
        }
        XCTAssertEqual(Set(seen).count, 6, "\(seen)")
        until("the tour is over") { !self.next.exists && self.home.isHittable }
        picture("tour-home")
        XCTAssertEqual(apps, ["app-youtube", "app-instagram", "app-tiktok", "app-gallery"])
        XCTAssertFalse(app.buttons["turn-on"].exists, "Sukut is off")
        app.buttons["app-gallery"].tap()
        until("Music Filter is on") { self.says(self.T("Music Filter", "مرشّح الموسيقى")) }
        // It does not come a second time.
        app.terminate()
        app.launchArguments = Array(app.launchArguments.dropLast(2))
        app.launch()
        wait(home)
        XCTAssertFalse(next.exists)
    }

    /// Six taps as fast as they come, without looking.
    func testContinueWithoutWaiting() {
        startFresh()
        wait(next)
        let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: next.frame.midX, dy: next.frame.midY))
        for _ in 1...6 { spot.tap() }
        until("Home", 6) { !self.next.exists && self.home.isHittable }
        XCTAssertEqual(apps.count, 4)
    }

    /// Everything the hands can play with, and choices that count.
    func testPlaying() {
        startFresh()
        wait(next)
        sleep(4)
        app.descendants(matching: .any)["tour-letter"].firstMatch.press(forDuration: 1.6)
        until("the letter is on") { self.title == self.T("Sukut is on", "سُكوت يعمل") }
        picture("tour-played-1")
        next.tap()
        let music = app.descendants(matching: .any)["tour-music"].firstMatch
        wait(music)
        sleep(1)
        music.swipeUp(velocity: .fast)
        until("the music is gone") { !music.exists }
        picture("tour-played-2")
        next.tap()
        wait(strict)
        strict.tap()
        until("strict") { self.strict.isSelected && self.title == self.T("Strict", "صارم") }
        app.buttons[T("Custom Mix", "مزج مخصّص")].tap()
        wait(app.sliders.firstMatch)
        sleep(1)
        picture("tour-played-3")
        XCTAssertTrue(app.buttons["demo-play"].isHittable)
        next.tap()
        let tiktok = app.buttons["tour-app-tiktok"], x = app.buttons["tour-app-x"]
        until("the apps") { x.exists && tiktok.isSelected && !x.isSelected }
        sleep(1)
        tiktok.tap()
        x.tap()
        until("picked") { x.isSelected && !tiktok.isSelected }
        picture("tour-played-4")
        next.tap()
        for i in 0..<7 { let ad = app.buttons["tour-ad-\(i)"]; wait(ad); if i == 0 { sleep(1) }; ad.tap() }
        until("no ads are left") { !self.app.buttons["tour-ad-6"].exists }
        next.tap()
        let film = app.descendants(matching: .any)["tour-film"].firstMatch
        wait(film)
        sleep(1)
        film.swipeDown(velocity: .fast)
        until("the copy is ready") { self.title == self.T("A copy without music", "نسخة بلا موسيقى") }
        picture("tour-played-6")
        next.tap()
        until("Home") { !self.next.exists && self.home.isHittable }
        XCTAssertEqual(Set(apps), ["app-youtube", "app-instagram", "app-x", "app-gallery"])
        // Trying a mode in the tour does not change the real one.
        app.buttons["app-gallery"].tap()
        until("Music Filter is still chosen") { self.says(self.T("Music Filter", "مرشّح الموسيقى")) }
    }

    func testBackAndSkip() {
        startFresh()
        wait(next)
        XCTAssertFalse(app.buttons["intro-back"].exists && app.buttons["intro-back"].isEnabled, "Back on the first page")
        let first = title
        next.tap()
        until("the second page") { self.title != first }
        app.buttons["intro-back"].tap()
        until("the first page") { self.title == first }
        app.buttons["intro-skip"].tap()
        until("Home") { !self.next.exists && self.home.isHittable }
        XCTAssertEqual(apps, ["app-youtube", "app-instagram", "app-tiktok", "app-gallery"])
    }

    /// The recording tells its story, and the modes can then be tried on it.
    func testHearTheDifference() {
        app.launchArguments = ["-AppleLanguages", arabic ? "(ar)" : "(en)", "-AppleLocale", arabic ? "ar_SA" : "en_US", "-on", "YES", "-show", "intro", "-step", "2", "-mode", "music"]
        app.launch()
        let play = app.buttons["demo-play"]
        wait(play)
        // Back and forward again. The recording must still play.
        app.buttons["intro-back"].tap()
        until("the page before") { !play.exists }
        next.tap()
        wait(play)
        sleep(1)
        play.tap()
        until("without Sukut", 6) { self.title == self.T("Without Sukut", "بدون سُكوت") }
        picture("demo-without")
        until("Music Filter", 8) { self.title == self.T("Music Filter", "مرشّح الموسيقى") }
        until("Strict", 12) { self.title == self.T("Strict", "صارم") }
        picture("demo-strict")
        until("the end", 14) { play.label == self.T("Hear it again", "اسمعه مرة أخرى") }
        app.buttons[T("Custom Mix", "مزج مخصّص")].tap()
        until("it plays with the chosen mode") { play.label == self.T("Stop", "إيقاف") && self.title == self.T("Custom Mix", "مزج مخصّص") }
        next.tap()
        until("the next page") { !play.exists }
    }

    /// Someone who already has apps keeps them, also when the tour is taken again.
    func testTourKeepsHome() {
        start()
        wait(home)
        let before = apps
        app.buttons["tab-settings"].tap()
        let again = app.buttons["show-intro"]
        reveal(again)
        again.tap()
        for _ in 1...6 { wait(next); next.tap(); usleep(500_000) }
        until("Home") { !self.next.exists && self.home.isHittable }
        XCTAssertEqual(Array(apps.prefix(before.count)), before)
    }
}
