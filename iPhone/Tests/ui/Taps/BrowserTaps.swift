import XCTest

final class BrowserTaps: Taps {
    private func openPage(_ address: String = "127.0.0.1:8765/index.html?kind=webm") {
        start()
        app.buttons[T("Search or enter a website", "ابحث أو أدخل عنوان موقع")].firstMatch.tap()
        type("http://" + address)
        wait(sukut)
    }

    /// Plays a page and checks that the button tells the truth: filtering, then off, then filtering again.
    func testPageIsFilteredAndHonest() {
        openPage()
        let video = app.webViews.firstMatch
        wait(video)
        XCTAssertEqual(sukut.value as? String, T("Sukut is on", "سُكوت يعمل"))
        let player = app.webViews.otherElements.matching(NSPredicate(format: "value CONTAINS[c] 'second' OR value CONTAINS 'ثاني' OR value CONTAINS 'ثوان'")).firstMatch
        wait(player)
        player.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        until("filtering is shown") { sukut.value as? String == T("Music is being removed", "تُزال الموسيقى الآن") }
        picture("page-filtering")
        sukut.tap()
        let power = app.switches[T("Sukut", "سُكوت")].exists ? app.switches[T("Sukut", "سُكوت")] : app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'sukut-button'", T("Sukut", "سُكوت"))).firstMatch
        wait(power)
        picture("panel-filtering")
        power.tap()
        until("off is shown") { [T("Sukut is off", "سُكوت متوقّف"), T("play their original sound", "كما هو")].allSatisfy { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", $0)).firstMatch.exists } }
        picture("panel-off")
        power.tap()
        until("filtering is shown again") { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", T("Music is being removed", "تُزال الموسيقى الآن"))).firstMatch.exists }
        app.buttons[T("Strict", "صارم")].tap()
        until("strict is chosen") { app.buttons[T("Strict", "صارم")].isSelected }
        app.buttons[T("Custom Mix", "مزج مخصّص")].tap()
        wait(app.sliders.firstMatch)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.9)
        picture("panel-custom")
        app.buttons[T("Close", "إغلاق")].firstMatch.tap()
        until("still filtering after the panel closed") { sukut.value as? String == T("Music is being removed", "تُزال الموسيقى الآن") }
    }

    func testBarsShrinkAndReturn() {
        openPage("127.0.0.1:8765/look.html?look=bright")
        wait(app.webViews.staticTexts["A long page"])
        XCTAssertTrue(app.webViews.staticTexts["Page home"].isHittable, "the page's own bar is hidden behind Sukut's")
        picture("bars-open")
        app.webViews.firstMatch.swipeUp()
        until("bars are small", 4) { !app.buttons[T("Share", "مشاركة")].exists }
        XCTAssertTrue(sukut.isHittable)
        picture("bars-small")
        app.webViews.firstMatch.swipeDown()
        until("bars return", 4) { app.buttons[T("Share", "مشاركة")].isHittable }
    }

    /// A page keeps its place under the clock after a reload, on the next page and when the bars change.
    func testPageStaysBelowTheClock() {
        openPage("127.0.0.1:8765/look.html")
        let title = app.webViews.staticTexts["A long page"]
        wait(title)
        sleep(1)
        let place = title.frame.minY
        XCTAssertGreaterThan(place, 60, "behind the clock")
        for _ in 0..<2 {
            app.buttons[T("Reload", "إعادة التحميل")].tap()
            sleep(2)
            XCTAssertEqual(title.frame.minY, place, accuracy: 1, "moved after a reload")
        }
        app.buttons[T("Address", "العنوان")].tap()
        type("http://127.0.0.1:8765/look.html?look=dark")
        wait(title)
        sleep(2)
        XCTAssertEqual(title.frame.minY, place, accuracy: 1, "moved on the next page")
    }

    /// The old address is selected, so typing replaces it.
    func testTypingReplacesTheAddress() {
        openPage("127.0.0.1:8765/look.html")
        wait(app.webViews.staticTexts["A long page"])
        app.buttons[T("Address", "العنوان")].tap()
        let field = app.textFields["address-field"].exists ? app.textFields["address-field"] : app.descendants(matching: .any)["address-field"]
        wait(field)
        XCTAssertTrue((field.value as? String)?.contains("look.html") == true)
        sleep(1)
        picture("address-selected")
        field.typeText("127")
        XCTAssertEqual(field.value as? String, "127")
        app.buttons[T("Cancel", "إلغاء")].firstMatch.tap()
        wait(app.webViews.staticTexts["A long page"])
    }

    func testBackForwardReloadHome() {
        openPage("127.0.0.1:8765/look.html")
        let next = app.webViews.links["Next page"]
        for _ in 0..<14 where !(next.exists && next.isHittable) { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        next.tap()
        wait(app.webViews.staticTexts["webm"])
        let back = app.buttons[T("Back", "رجوع")], forward = app.buttons[T("Forward", "للأمام")]
        XCTAssertFalse(forward.isEnabled)
        back.tap()
        wait(app.webViews.staticTexts["A long page"])
        app.webViews.firstMatch.swipeDown()
        wait(forward)
        until("forward is possible") { forward.isEnabled }
        forward.tap()
        wait(app.webViews.staticTexts["webm"])
        app.buttons[T("Reload", "إعادة التحميل")].tap()
        wait(app.webViews.staticTexts["webm"])
        app.buttons[T("Home", "الرئيسية")].tap()
        wait(app.buttons["home-gallery"])
        app.buttons[T("Return to page", "العودة إلى الصفحة")].tap()
        wait(app.webViews.staticTexts["webm"])
    }

    func testTabs() {
        openPage("127.0.0.1:8765/look.html")
        wait(app.webViews.staticTexts["A long page"])
        app.buttons[T("Tabs", "التبويبات")].tap()
        wait(app.buttons["new-tab"])
        picture("tabs-one")
        app.buttons["new-tab"].tap()
        wait(app.buttons["home-gallery"])
        app.buttons[T("Search or enter a website", "ابحث أو أدخل عنوان موقع")].firstMatch.tap()
        type("http://127.0.0.1:8765/index.html?kind=file")
        wait(app.webViews.staticTexts["file"])
        app.buttons[T("Tabs", "التبويبات")].tap()
        wait(app.buttons["Sukut look page"])
        picture("tabs-two")
        app.buttons["Sukut look page"].tap()
        wait(app.webViews.staticTexts["A long page"])
        app.buttons[T("Tabs", "التبويبات")].tap()
        app.buttons[T("Close Sukut test page", "إغلاق Sukut test page")].tap()
        until("one tab is left") { !app.buttons["Sukut test page"].exists }
        app.buttons["Sukut look page"].tap()
        wait(app.webViews.staticTexts["A long page"])
    }

    func testNewWindowOpensInATab() {
        openPage("127.0.0.1:8765/look.html")
        let link = app.webViews.links["New window"]
        for _ in 0..<14 where !(link.exists && link.isHittable) { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        link.tap()
        wait(app.webViews.staticTexts["file"])
        XCTAssertTrue(["2", "٢"].contains(app.buttons[T("Tabs", "التبويبات")].value as? String))
    }

    func testAnswersForMissingPages() {
        openPage("127.0.0.1:8799/")
        wait(app.staticTexts[T("The website didn’t answer", "لم يستجب الموقع")])
        picture("page-problem")
    }

    /// A page may ask, but it cannot trap the person in questions.
    func testPageQuestionsCanBeStopped() {
        openPage("127.0.0.1:8765/ask.html")
        app.webViews.buttons["Ask six times"].tap()
        let stop = app.alerts.buttons[T("Stop this page’s messages", "إيقاف رسائل هذه الصفحة")]
        for i in 1...3 {
            wait(app.alerts.staticTexts["Question \(i)"])
            XCTAssertFalse(stop.exists)
            app.alerts.buttons[T("OK", "حسنًا")].tap()
        }
        wait(app.alerts.staticTexts["Question 4"])
        picture("page-question")
        stop.tap()
        wait(app.webViews.staticTexts["Yes 3"])
        XCTAssertFalse(app.alerts.firstMatch.exists)
        // Another app opens only after a question, and never because the page alone wants it.
        app.webViews.buttons["Jump to an app"].tap()
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        app.webViews.links["Message link"].tap()
        let stay = app.alerts.buttons[T("Stay in Sukut", "البقاء في سُكوت")]
        wait(stay)
        picture("other-app")
        stay.tap()
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// The Sukut control belongs to one page. It must not go on describing it when another tab comes to the front.
    func testPanelClosesWhenAnotherTabOpens() {
        openPage("127.0.0.1:8765/ask.html")
        wait(app.webViews.links["New window"])
        sukut.tap()
        let strict = app.buttons[T("Strict", "صارم")]
        wait(strict)
        app.webViews.links["New window"].tap()
        wait(app.webViews.staticTexts["file"])
        until("the control closed") { !strict.exists }
        XCTAssertTrue(sukut.isHittable)
    }

    /// A pasted address with a mistake is never sent to a search engine.
    func testWrongAddressIsNotSearched() {
        start()
        app.buttons[T("Search or enter a website", "ابحث أو أدخل عنوان موقع")].firstMatch.tap()
        let field = app.textFields["address-field"].exists ? app.textFields["address-field"] : app.descendants(matching: .any)["address-field"]
        wait(field)
        field.typeText("https://bad host/a?token=1")
        wait(app.staticTexts[T("Check this address. Sukut can’t open it.", "تحقّق من هذا العنوان. لا يستطيع سُكوت فتحه.")])
        field.typeText("\n")
        sleep(1)
        XCTAssertFalse(sukut.exists, "something was opened")
    }

    func testSideways() {
        openPage("127.0.0.1:8765/look.html?look=busy")
        wait(app.webViews.staticTexts["A long page"])
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        until("rotated") { app.frame.width > app.frame.height && sukut.isHittable }
        sleep(1)
        picture("sideways-page")
        sukut.tap()
        let strict = app.buttons[T("Strict", "صارم")]
        wait(strict)
        sleep(1)
        XCTAssertTrue(strict.isHittable)
        picture("sideways-panel")
    }

    private func number(_ prefix: String) -> Int {
        let text = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        return Int(text.label.split(separator: " ").last ?? "") ?? -1
    }

    /// A tab behind another one is silent and does not play on. It can play again when it comes back.
    func testHiddenTabIsSilent() {
        openPage("127.0.0.1:8765/plays.html")
        wait(app.webViews.buttons["Play now"])
        app.webViews.buttons["Play now"].tap()
        until("plays") { number("at ") >= 2 }
        until("filtered") { (sukut.value as? String)?.contains(T("Music is being removed", "تُزال الموسيقى الآن")) == true }
        app.buttons[T("Tabs", "التبويبات")].tap()
        wait(app.buttons[T("New tab", "تبويب جديد")])
        app.buttons[T("New tab", "تبويب جديد")].tap()
        wait(app.buttons[T("Search or enter a website", "ابحث أو أدخل عنوان موقع")].firstMatch)
        sleep(8)
        app.buttons[T("Tabs", "التبويبات")].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sukut playing page'")).firstMatch
        wait(card)
        card.tap()
        wait(app.webViews.buttons["Play now"])
        let stopped = number("paused at "), now = number("at ")
        XCTAssertGreaterThanOrEqual(stopped, 0, "the hidden page was never paused")
        XCTAssertLessThanOrEqual(now - stopped, 1, "it played on behind another tab")
        app.webViews.buttons["Play now"].tap()
        until("plays again") { number("at ") >= now + 2 }
        until("filtered again") { (sukut.value as? String)?.contains(T("Music is being removed", "تُزال الموسيقى الآن")) == true }
    }

    /// iOS shows page videos in its own full-screen player. The sound must go on and Sukut must still filter afterwards.
    func testPageVideoFullScreen() {
        openPage("127.0.0.1:8765/plays.html")
        wait(app.webViews.buttons["Play now"])
        app.webViews.buttons["Play now"].tap()
        until("plays") { number("at ") >= 1 }
        let before = number("at ")
        app.webViews.buttons["Fill the screen"].tap()
        let done = app.buttons.matching(NSPredicate(format: "identifier == 'AVFullScreenDismissButton' OR label IN %@", ["Close", "Done", "إغلاق", "تم"])).firstMatch
        sleep(4)
        if !(done.exists && done.isHittable) { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap() }
        picture("page-full-screen")
        wait(done)
        // A television would play the original sound, so there must be no way to send the video there.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'AirPlay' OR identifier CONTAINS 'AirPlay' OR identifier CONTAINS 'RoutePicker'")).firstMatch.exists, "AirPlay is offered")
        // Apple's player shows its own mute button. It must not bring the original sound back.
        // In the simulator the button only changes the volume.
        let mute = app.buttons["Mute/Unmute"]
        XCTAssertTrue(mute.exists, "no mute button to try")
        mute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        if mute.exists && mute.isHittable { mute.press(forDuration: 1) }
        sleep(1)
        if !(done.exists && done.isHittable) { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap() }
        done.tap()
        until("left") { app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'left full screen' OR label BEGINSWITH 'paused'")).firstMatch.exists }
        XCTAssertGreaterThanOrEqual(number("at "), before + 3, "it stopped in full screen")
        XCTAssertLessThanOrEqual(number("original heard "), 60, "the original sound came back")
        app.webViews.buttons["Play now"].tap()
        until("filtered") { (sukut.value as? String)?.contains(T("Music is being removed", "تُزال الموسيقى الآن")) == true }
        wait(sukut)
    }

    func testStoppedPageIsHonest() {
        start(["-show", "crash", "-url", "http://127.0.0.1:8765/plays.html"])
        wait(app.webViews.buttons["Play now"])
        app.webViews.buttons["Play now"].tap()
        wait(app.staticTexts[T("This page stopped", "توقّفت هذه الصفحة")], 15)
        XCTAssertFalse((sukut.value as? String)?.contains(T("Music is being removed", "تُزال الموسيقى الآن")) == true)
        picture("page-stopped")
        app.buttons[T("Try again", "إعادة المحاولة")].firstMatch.tap()
        let play = app.webViews.buttons["Play now"]
        wait(play)
        play.tap()
        until("it plays and is filtered again") { sukut.value as? String == T("Music is being removed", "تُزال الموسيقى الآن") }
        until("the video moves") { !app.webViews.staticTexts["at 0"].exists }
    }

    func testManyTabsKeepFewPages() {
        start(["-show", "many", "-url", "http://127.0.0.1:8765/look.html"])
        let said = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'awake'")).firstMatch
        wait(said, 40)
        picture("many-tabs")
        let words = said.label.split(separator: " "), awake = words.firstIndex { $0.hasPrefix("awake") }.flatMap { Int(words[$0 - 1]) } ?? 99
        XCTAssertTrue(said.label.contains("12"), said.label)
        XCTAssertLessThanOrEqual(awake, 4, said.label)
    }

    /// The switch for one website changes only that website, and the page loads again at once.
    func testAdsOnOneSite() {
        openPage("127.0.0.1:8765/ads.html")
        wait(app.webViews.staticTexts["Not an ad"])
        until("ads are gone") { !app.webViews.staticTexts["Ad"].exists }
        func change() {
            sukut.tap()
            let toggle = app.switches.matching(NSPredicate(format: "label CONTAINS %@", T("Block ads here", "حجب الإعلانات هنا"))).firstMatch
            wait(toggle)
            (toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle).tap()
        }
        func closePanel() { app.buttons[T("Close", "إغلاق")].firstMatch.tap(); until("closed") { !app.switches.firstMatch.exists } }
        change()
        until("ads are shown") { app.webViews.staticTexts["Ad"].exists }
        picture("ads-allowed")
        closePanel()
        change()
        until("ads are gone again") { !app.webViews.staticTexts["Ad"].exists }
        closePanel()
    }

    /// Clearing removes what websites keep on the phone. The page counts its visits there.
    func testClearWebsiteData() {
        openPage("127.0.0.1:8765/plays.html")
        until("first visit") { number("visit ") >= 1 }
        let first = number("visit ")
        app.buttons[T("Reload", "إعادة التحميل")].tap()
        until("second visit") { number("visit ") == first + 1 }
        app.buttons[T("Home", "الرئيسية")].firstMatch.tap()
        app.buttons[T("Settings", "الإعدادات")].firstMatch.tap()
        let clear = app.buttons["clear-website-data"]
        for _ in 0..<8 where !(clear.exists && clear.isHittable) { app.swipeUp() }
        clear.tap()
        let sure = app.buttons.matching(NSPredicate(format: "label IN %@", ["Clear data", "مسح البيانات"])).firstMatch
        wait(sure)
        sure.tap()
        sleep(3)
        openPage("127.0.0.1:8765/plays.html")
        until("counted from one") { number("visit ") == 1 }
    }

    /// The pixel in the middle of the screen's width at a height, from 0 (black) to 255.
    private func brightness(at y: CGFloat, x: CGFloat = 0.5) -> Double {
        let image = XCUIScreen.main.screenshot().image.cgImage!, place = CGPoint(x: CGFloat(image.width) * x, y: CGFloat(image.height) * y)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -place.x, y: place.y - CGFloat(image.height) + 1, width: CGFloat(image.width), height: CGFloat(image.height)))
        return 0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])
    }
    /// The brightest and darkest pixel of the clock, which stands left of the camera.
    private func clock() -> (dark: Double, bright: Double) {
        let all = stride(from: 0.13, through: 0.25, by: 0.004).map { brightness(at: 0.0415, x: $0) }
        return (all.min()!, all.max()!)
    }

    /// The clock stays readable over a black top bar on a white page, as YouTube has it.
    func testClockOverPageBars() {
        openPage("127.0.0.1:8765/look.html?look=bright&top=1")
        wait(app.webViews.staticTexts["A long page"])
        until("white clock on black") { let c = clock(); return c.dark < 60 && c.bright > 200 }
        picture("clock-black-bar")
        app.buttons[T("Address", "العنوان")].tap()
        type("http://127.0.0.1:8765/look.html?look=bright")
        wait(app.webViews.staticTexts["A long page"])
        until("black clock on white") { let c = clock(); return c.dark < 60 && c.bright > 200 && brightness(at: 0.0415, x: 0.08) > 200 }
        picture("clock-white-page")
    }

    /// A feed with a fixed height leaves no strip of another color when the bars shrink.
    func testFeedLeavesNoStrip() {
        openPage("127.0.0.1:8765/look.html?feed=1&unit=svh")
        wait(app.webViews.staticTexts["Part 1"])
        app.webViews.firstMatch.swipeUp()
        until("the bars are small") { !app.buttons[T("Share", "مشاركة")].exists }
        wait(app.webViews.staticTexts["Part 2"])
        XCTAssertTrue(app.webViews.staticTexts["Part 2"].isHittable)
        until("filtering") { (sukut.value as? String)?.contains(T("Music is being removed", "تُزال الموسيقى الآن")) == true }
        picture("feed-small-bars")
    }

    /// Swiping from the edge goes back, from the right edge in Arabic.
    /// A page that does not open covers the one before it. That one must not play on unseen, "Try again" must mean
    /// the new address, and Back must lead to the page before.
    func testFailedPageIsSilentAndTriedAgain() {
        openPage("127.0.0.1:8765/plays.html")
        let play = app.webViews.buttons["Play now"], problem = app.staticTexts[T("The website didn’t answer", "لم يستجب الموقع")]
        wait(play)
        play.tap()
        until("filtering is shown") { sukut.value as? String == T("Music is being removed", "تُزال الموسيقى الآن") }
        app.buttons[T("Address", "العنوان")].tap()
        type("http://127.0.0.1:8799/")
        wait(problem)
        picture("page-failed")
        XCTAssertFalse(play.exists, "the page before it can still be reached")
        app.buttons[T("Tabs", "التبويبات")].tap()
        let done = app.buttons.matching(NSPredicate(format: "label IN %@", ["Done", "تم"])).firstMatch
        wait(done)
        XCTAssertFalse(app.buttons["Sukut playing page"].exists, "the tab carries the title of the page before it")
        picture("tab-failed")
        done.tap()
        wait(problem)
        until("nothing plays") { sukut.value as? String == T("Sukut is on", "سُكوت يعمل") }
        sleep(4)
        app.buttons[T("Try again", "إعادة المحاولة")].firstMatch.tap()
        sleep(3)
        XCTAssertTrue(problem.exists, "it opened another address")
        XCTAssertFalse(play.exists)
        app.buttons[T("Back", "رجوع")].tap()
        wait(play)
        func words(_ start: String) -> String { app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch.label }
        let paused = Int(words("paused at ").split(separator: " ").last ?? "") ?? -1, at = Int(words("at ").split(separator: " ").last ?? "") ?? -9
        XCTAssertGreaterThanOrEqual(paused, 0)
        XCTAssertLessThanOrEqual(abs(at - paused), 1, "it played on behind the notice")
        XCTAssertFalse(problem.exists)
        play.tap()
        until("it plays and is filtered again") { sukut.value as? String == T("Music is being removed", "تُزال الموسيقى الآن") }
        picture("back-from-failed")
    }

    func testSwipeBack() {
        openPage("127.0.0.1:8765/look.html")
        wait(app.webViews.staticTexts["A long page"])
        app.buttons[T("Address", "العنوان")].tap()
        type("http://127.0.0.1:8765/ask.html")
        wait(app.webViews.buttons["Ask six times"])
        sleep(3)
        // The simulator accepts only a fast finger exactly from the edge. Apple's Safari behaves the same there.
        let from: CGFloat = arabic ? 1 : 0, to: CGFloat = arabic ? 0.2 : 0.8
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)), withVelocity: 2500, thenHoldForDuration: 0.05)
        sleep(2)
        picture("swiped-back")
        wait(app.webViews.staticTexts["A long page"])
        XCTAssertFalse(app.webViews.buttons["Ask six times"].exists)
    }
}
