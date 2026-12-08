import XCTest

final class MissAVUITests: XCTestCase {
    @MainActor
    func testReadingKeepsDockHiddenAndChapterHeaderResizesSheet() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.startupSite", "jmcomic", "-library.remembersHistory", "YES"]
        app.launch()
        let book = app.buttons["城市漫步"]
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        let dock = app.tabBars.firstMatch
        XCTAssertTrue(dock.isHittable)
        let read = app.buttons.matching(NSPredicate(format: "label IN %@", ["开始阅读", "继续阅读"])).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        read.tap()

        let pages = app.webViews["comicReaderPages"]
        func revealControls() {
            XCTAssertTrue(pages.waitForExistence(timeout: 10))
            XCTAssertFalse(dock.exists && dock.isHittable)
            pages.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["选章"].waitForExistence(timeout: 5))
            XCTAssertFalse(dock.exists && dock.isHittable)
        }
        revealControls()
        app.buttons["选章"].tap()
        let header = app.staticTexts["chapterSheetHeader"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let halfY = header.frame.midY
        app.descendants(matching: .any).matching(identifier: "chapterSheetList").firstMatch.swipeUp()
        XCTAssertEqual(header.frame.midY, halfY, accuracy: 8)
        let handle = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handle.press(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: -halfY * 0.7)))
        XCTAssertLessThan(header.frame.midY, halfY - 40)
        app.buttons["完成"].tap()

        app.buttons["刷新"].tap()
        XCTAssertTrue(app.buttons["选章"].waitForNonExistence(timeout: 5))
        revealControls()
        app.buttons["返回"].tap()
        XCTAssertTrue(app.navigationBars["漫画详情"].waitForExistence(timeout: 5))
        XCTAssertTrue(dock.isHittable)
        app.navigationBars["漫画详情"].buttons.element(boundBy: 0).tap()
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "继续阅读")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        resume.tap()
        revealControls()
        app.buttons["目录"].tap()
        XCTAssertTrue(app.navigationBars["漫画详情"].waitForExistence(timeout: 10))
        XCTAssertTrue(dock.isHittable)
    }

    @MainActor
    func testComicOrderAndPeriodSurvivePaging() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.startupSite", "jmcomic"]
        app.launch()
        app.tabBars.buttons["发现"].tap()
        app.buttons["短篇"].tap()
        let sort = app.buttons["排序"]
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        sort.tap()
        app.buttons["最多愛心"].tap()
        let hearts = app.buttons.matching(identifier: "排序").matching(NSPredicate(format: "value CONTAINS %@", "最多愛心")).firstMatch
        XCTAssertTrue(hearts.waitForExistence(timeout: 10))
        sort.tap()
        app.buttons["時間 本月"].tap()
        let both = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "最多愛心", "時間 本月")
        let selected = app.buttons.matching(identifier: "排序").matching(both).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
        app.buttons["跳转页数"].tap()
        let jump = app.alerts.firstMatch
        jump.textFields.firstMatch.typeText("2")
        jump.buttons["跳转"].tap()
        let pageTwo = app.buttons.matching(identifier: "跳转页数").matching(NSPredicate(format: "value == %@", "第 2 页")).firstMatch
        XCTAssertTrue(pageTwo.waitForExistence(timeout: 10))
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
    }

    @MainActor
    func testDetailAndPlayerOpenVerificationAndResumeAutomatically() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.site", "hanime1", "-library.cardPreviews", "NO"]
        app.launch()
        app.tabBars.buttons["发现"].tap()
        let genre = app.buttons["分类 · 全部"]
        XCTAssertTrue(genre.waitForExistence(timeout: 12))
        genre.tap()
        app.buttons["MMD"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "MMD 最新上市 第1页")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        let confirm = app.webViews.buttons["确认访问"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["色彩样片 C · 完整版"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["站点验证"].waitForNonExistence(timeout: 5))
        app.buttons.matching(identifier: "播放影片").firstMatch.tap()
        // A new WebKit process loads the film inside the full-screen player.
        XCTAssertTrue(confirm.waitForExistence(timeout: 35))
        confirm.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testHanimeHomeSectionsAndDiscoveryVerification() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.site", "hanime1", "-library.cardPreviews", "NO",
                               "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        XCTAssertTrue(app.staticTexts["最新上市"].waitForExistence(timeout: 15))
        let more = app.buttons["更多3DCG"]
        if !more.isHittable { app.swipeUp() }
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.navigationBars["3DCG"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["发现"].tap()
        let categories = app.buttons["分类 · 全部"]
        XCTAssertTrue(categories.waitForExistence(timeout: 12))
        categories.tap()
        app.buttons["3DCG"].tap()
        XCTAssertTrue(app.buttons["分类 · 3DCG"].waitForExistence(timeout: 8))
        app.buttons["排序"].tap()
        app.buttons["觀看次數"].tap()
        let gate = app.webViews.buttons["确认访问"]
        XCTAssertTrue(gate.waitForExistence(timeout: 10))
        gate.tap()
        let sorted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3DCG 觀看次數 第1页")).firstMatch
        XCTAssertTrue(sorted.waitForExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["站点验证"].waitForNonExistence(timeout: 5))
        app.buttons["跳转页数"].tap()
        let jump = app.alerts.firstMatch
        jump.textFields.firstMatch.typeText("2")
        jump.buttons["跳转"].tap()
        let jumped = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3DCG 觀看次數 第2页")).firstMatch
        XCTAssertTrue(jumped.waitForExistence(timeout: 8))
        let next = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3DCG 觀看次數 第3页")).firstMatch
        app.swipeUp()
        XCTAssertTrue(next.waitForExistence(timeout: 12))
    }

    @MainActor
    func testHanimeSearchPlaybackAndIndependentResumeAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.startupSite", "hanime1", "-library.searchScope", "hanime1",
                               "-library.cardPreviews", "NO", "-library.remembersHistory", "YES",
                               "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let switcher = app.buttons["切换片源，当前 MissAV"]
        if switcher.waitForExistence(timeout: 3) { switcher.tap(); app.buttons["Hanime1"].tap() }
        XCTAssertTrue(app.buttons["切换片源，当前 Hanime1"].waitForExistence(timeout: 5))
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        guard tabBar.buttons.count > 0 else { return XCTFail("找不到底部标签栏按钮") }
        tabBar.buttons.element(boundBy: tabBar.buttons.count - 1).tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("color\n")

        func button(containing text: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        let slider = app.sliders["播放进度"]
        func elapsed() throws -> Int {
            let clock = try XCTUnwrap(slider.value as? String)
            let parts = clock.split(separator: ":").compactMap { Int($0) }
            XCTAssertEqual(parts.count, 3)
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        func pauseAfterAdvancing() throws {
            let pause = app.buttons["暂停"]
            XCTAssertTrue(pause.waitForExistence(timeout: 20))
            let initial = try XCTUnwrap(slider.value as? String)
            let advancing = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == YES AND value != %@", initial), object: slider)
            XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 10), .completed)
            pause.tap()
        }
        let names = ["色彩样片 A", "色彩样片 B"]
        var positions: [Int] = []
        for (index, name) in names.enumerated() {
            let card = button(containing: name)
            XCTAssertTrue(card.waitForExistence(timeout: 15))
            card.tap()
            XCTAssertTrue(app.staticTexts[name + " · 完整版"].waitForExistence(timeout: 10))
            app.buttons.matching(identifier: "播放影片").firstMatch.tap()
            try pauseAfterAdvancing()
            slider.adjust(toNormalizedSliderPosition: index == 0 ? 0.2 : 0.6)
            positions.append(try elapsed())
            app.buttons["关闭播放器"].tap()
            XCTAssertTrue(button(containing: "继续").waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertGreaterThan(positions[0], 5)
        XCTAssertGreaterThan(positions[1] - positions[0], 20)

        app.terminate()
        app.launch()
        app.tabBars.buttons["我的"].tap()
        app.buttons["历史记录"].tap()
        for (index, name) in names.enumerated() {
            let record = button(containing: name)
            XCTAssertTrue(record.waitForExistence(timeout: 5))
            record.tap()
            let resume = button(containing: "继续")
            XCTAssertTrue(resume.waitForExistence(timeout: 5))
            resume.tap()
            try pauseAfterAdvancing()
            XCTAssertEqual(Double(try elapsed()), Double(positions[index]), accuracy: 4)
            app.buttons["关闭播放器"].tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    @MainActor
    func testDeniedPlaylistCanPlayOnSiteAndRetryCurrentFilm() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.site", "missav", "-library.cardPreviews", "NO"]
        app.launch()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "网页播放测试影片")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let play = app.buttons.matching(identifier: "播放影片").firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        let website = app.buttons["在网页中播放"]
        XCTAssertTrue(website.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "HTTP 403")).firstMatch.exists)
        XCTAssertFalse(app.navigationBars["站点验证"].exists)
        website.tap()
        let webPlay = app.webViews.buttons["开始网页播放"]
        XCTAssertTrue(webPlay.waitForExistence(timeout: 8))
        webPlay.tap()
        XCTAssertTrue(app.webViews.staticTexts["网页播放中"].waitForExistence(timeout: 12))
        app.navigationBars["网页播放"].buttons["关闭"].tap()
        app.buttons["重新载入影片"].tap()
        let progress = app.sliders["播放进度"]
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 20))
        let initial = try XCTUnwrap(progress.value as? String)
        let advancing = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == YES AND value != %@", initial), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 10), .completed)
    }

    @MainActor
    func testOpenFilmPlayAndReturn() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.site", "missav", "-library.cardPreviews", "NO"]
        app.launch()
        let hero = app.buttons["hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 25))
        hero.tap()
        let play = app.buttons.matching(identifier: "播放影片").firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 25))
        app.buttons["关闭播放器"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 8))
    }

    @MainActor
    func testLiveSiteWhenReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-library.site", "missav", "-library.cardPreviews", "NO"]
        app.launch()
        let hero = app.buttons["hero"]
        guard hero.waitForExistence(timeout: 18) else {
            throw XCTSkip("Live homepage requires website interaction or is unreachable from this runner.")
        }
        hero.tap()
        let play = app.buttons.matching(identifier: "播放影片").firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        guard app.buttons["暂停"].waitForExistence(timeout: 25) else {
            throw XCTSkip("The live film needs site interaction or is unavailable for native playback.")
        }
    }
}
