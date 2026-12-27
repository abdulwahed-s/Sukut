import XCTest

final class HomeTaps: Taps {
    func testPowerAndModesAreRemembered() {
        start(["-startsOn", "YES"])
        wait(app.buttons["home-gallery"])
        picture("home")
        wait(app.staticTexts[T("Sukut is on", "سُكوت يعمل")])
        let power = app.switches[T("Sukut", "سُكوت")].exists ? app.switches[T("Sukut", "سُكوت")] : app.buttons[T("Sukut", "سُكوت")]
        power.tap()
        wait(app.staticTexts[T("Sukut is off", "سُكوت متوقّف")])
        picture("home-off")
        power.tap()
        app.buttons[T("Custom Mix", "مزج مخصّص")].tap()
        wait(app.sliders.firstMatch)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 1)
        picture("home-custom")
        app.terminate()
        start()
        until("Custom Mix is remembered") { app.buttons[T("Custom Mix", "مزج مخصّص")].isSelected }
        wait(app.staticTexts[T("Sukut is on", "سُكوت يعمل")])
        app.buttons[T("Music Filter", "مرشّح الموسيقى")].tap()
        until("Music Filter is chosen") { app.buttons[T("Music Filter", "مرشّح الموسيقى")].isSelected }
    }

    /// With Custom Mix, whose slider makes Home taller.
    func testAddRenameReorderRemoveWebsite() {
        start(["-mode", "2"])
        let add = app.buttons["add-website"]
        wait(add)
        for old in ["Lessons", "Lessons 2"] where app.buttons[old].exists {  // an earlier run stopped half way
            app.buttons[old].press(forDuration: 1.2)
            app.buttons[T("Remove", "إزالة")].firstMatch.tap()
            until("the old website is gone") { !self.app.buttons[old].exists }
        }
        showOnHome(add)  // Custom Mix makes Home taller
        add.tap()
        let address = app.textFields["site-address"], name = app.textFields["site-name"]
        wait(address)
        address.tap()
        address.typeText("wrong")
        XCTAssertFalse(app.buttons[T("Save", "حفظ")].isEnabled)
        address.typeText(".example.com")
        name.tap()
        name.typeText("Lessons")
        picture("add-website")
        app.buttons[T("Save", "حفظ")].tap()
        let tile = app.buttons["Lessons"]
        wait(tile)
        // The same address again is refused, another page of that website is not.
        until("the page is closed") { !address.exists && add.isHittable }
        showOnHome(add)  // Custom Mix makes Home taller
        add.tap()
        wait(address)
        address.tap()
        address.typeText("https://www.wrong.example.com/")
        wait(app.staticTexts[T("This website is already on Home.", "هذا الموقع موجود في الرئيسية.")])
        picture("website-twice")
        XCTAssertFalse(app.buttons[T("Save", "حفظ")].isEnabled)
        address.typeText("lessons")
        XCTAssertTrue(app.buttons[T("Save", "حفظ")].isEnabled)
        app.buttons[T("Cancel", "إلغاء")].firstMatch.tap()
        app.terminate()
        start(["-mode", "2"])
        wait(tile)
        app.buttons[T("Edit websites", "تعديل المواقع")].tap()
        let row = app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Lessons'")).firstMatch
        wait(row)
        picture("edit-websites")
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder' OR label BEGINSWITH 'إعادة ترتيب'"))
        if handles.count > 1 {
            let last = handles.element(boundBy: handles.count - 1), first = handles.element(boundBy: 0)
            last.press(forDuration: 0.6, thenDragTo: first)
            until("the website moved to the top") { row.frame.minY <= app.cells.element(boundBy: 0).frame.minY + 2 }
        } else { XCTFail("no reorder handles") }
        app.buttons[T("Done", "تم")].firstMatch.tap()
        showOnHome(tile)
        tile.press(forDuration: 1.2)
        app.buttons[T("Edit", "تعديل")].firstMatch.tap()
        wait(name)
        name.tap()
        name.typeText(" 2")
        app.buttons[T("Save", "حفظ")].tap()
        let renamed = app.buttons["Lessons 2"]
        wait(renamed)
        showOnHome(renamed)
        renamed.press(forDuration: 1.2)
        app.buttons[T("Remove", "إزالة")].firstMatch.tap()
        until("the website is gone") { !renamed.exists }
        app.terminate()
        start(["-mode", "2"])
        wait(add)
        XCTAssertFalse(renamed.exists)
    }
}
