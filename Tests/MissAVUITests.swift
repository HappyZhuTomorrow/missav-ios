import XCTest

final class MissAVUITests: XCTestCase {
    @MainActor
    func testHanimeSearchPlaybackAndIndependentResumeAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launchArguments = ["-library.cardPreviews", "NO", "-library.remembersHistory", "YES",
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
