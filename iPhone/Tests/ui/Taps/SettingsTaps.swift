import XCTest

final class SettingsTaps: Taps {
    private func openSettings() {
        start()
        let settings = app.buttons["settings"]
        wait(settings)
        settings.tap()
        wait(app.buttons["choose-icon"])
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }

    func testAppearanceAndIcons() {
        openSettings()
        picture("settings")
        for name in [T("Dark", "داكن"), T("Light", "فاتح"), T("System", "النظام")] {
            let button = app.buttons[name].firstMatch
            button.tap()
            until("appearance selected") { button.isSelected }
        }
        app.buttons["choose-icon"].tap()
        wait(app.buttons["design-pulse"])
        picture("icon-chooser")
        for mark in ["blue", "pulse", "soft", "wave", "wordmark", "gold"] {
            XCTAssertTrue(app.buttons["design-" + mark].exists)
        }
        for color in ["black", "graphite", "navy", "forest", "teal", "plum", "burgundy", "raspberry"] {
            XCTAssertTrue(app.buttons["color-" + color].exists)
        }
        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'design-' AND selected == true")).firstMatch.identifier
        let other = original == "design-pulse" ? "design-blue" : "design-pulse"
        if app.buttons[other].isEnabled {
            for id in [other, original] {
                let button = app.buttons[id]
                button.tap()
                sleep(1)
                picture("icon-change")
                // iOS itself confirms the new icon, in the phone's language, with one button.
                let receipt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
                if receipt.waitForExistence(timeout: 4), receipt.buttons.count == 1 { receipt.buttons.firstMatch.tap() }
                until("chosen icon") { button.isSelected }
            }
        }
    }

    func testBrowserPreferences() {
        openSettings()
        for id in ["starts-on", "block-ads"] {
            let toggle = app.switches[id].firstMatch
            reveal(toggle)
            let before = toggle.value as? String
            toggle.tap()
            until("switch changed") { toggle.value as? String != before }
            toggle.tap()
            until("switch restored") { toggle.value as? String == before }
        }
        let clear = app.buttons["clear-website-data"]
        reveal(clear)
        let search = app.buttons["search-engine"].firstMatch
        wait(search)
        let providers = ["Google", "Bing", "DuckDuckGo"]
        let current = providers.first { search.label.contains($0) || (search.value as? String)?.contains($0) == true }
        search.tap()
        for provider in providers { wait(app.buttons[provider].firstMatch) }
        picture("settings-search")
        app.buttons[current ?? "DuckDuckGo"].firstMatch.tap()
        clear.tap()
        let cancel = app.buttons[T("Cancel", "إلغاء")].firstMatch
        wait(cancel)
        picture("clear-website-data")
        cancel.tap()
        wait(clear)
    }

    func testHelpAndIntroduction() {
        openSettings()
        let help = app.buttons["help"]
        reveal(help)
        picture("settings-about")
        help.tap()
        wait(app.staticTexts[T("No sound", "لا أسمع صوتًا")])
        picture("settings-help")
        app.navigationBars[T("Help", "المساعدة")].buttons.firstMatch.tap()
        wait(help)
        let intro = app.buttons["show-intro"]
        reveal(intro)
        intro.tap()
        let next = app.buttons["intro-next"]
        wait(next)
        picture("intro-welcome")
        next.tap()
        wait(app.staticTexts[T("Open it in Sukut", "افتحه في سُكوت")])
        picture("intro-how")
        next.tap()
        wait(app.staticTexts[T("Choose a mode", "اختر وضع الصوت")])
        picture("intro-options")
        let choices = app.scrollViews["intro-page"]
        let custom = choices.buttons[T("Custom Mix", "مزج مخصّص")]
        wait(custom)
        custom.tap()
        wait(app.sliders.firstMatch)
        picture("intro-mode")
        choices.buttons[T("Music Filter", "مرشّح الموسيقى")].tap()
        next.tap()
        wait(intro)
        intro.tap()
        let skip = app.buttons["intro-skip"]
        wait(skip)
        skip.tap()
        wait(intro)
    }

    /// The language is chosen in iPhone's own Settings, so the row has to lead there, and a language row has to
    /// be there also on an iPhone with one language (UIPrefersShowingLanguageSettings in Info.plist).
    func testLanguageLeadsToSettings() {
        openSettings()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", T("Choose Sukut’s language", "اختر لغة سُكوت"))).firstMatch
        reveal(row)
        row.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
        // The simulator sometimes stops at the first page of Settings.
        let page = settings.navigationBars["Sukut"].firstMatch
        if !page.waitForExistence(timeout: 6) { app.activate(); wait(row); row.tap() }
        if !page.waitForExistence(timeout: 6) {
            let apps = settings.buttons["Apps"].firstMatch, sukutRow = settings.buttons["Sukut"].firstMatch
            for _ in 0..<8 where !apps.exists || !apps.isHittable { settings.swipeUp() }
            apps.tap()
            for _ in 0..<8 where !sukutRow.waitForExistence(timeout: 2) || !sukutRow.isHittable { settings.swipeUp() }
            sukutRow.tap()
        }
        let language = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Language' OR label CONTAINS 'اللغة'")).firstMatch
        let found = language.waitForExistence(timeout: 8)
        picture("settings-of-iphone")
        XCTAssertTrue(found, "no language row in iPhone's Settings")
        app.activate()
        wait(row)
    }
}
