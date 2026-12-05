import XCTest

final class MissAVUITests: XCTestCase {
    @MainActor
    func testOpenFilmPlayAndReturn() throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launch()
        let hero = app.buttons["hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 25))
        hero.tap()
        let status = app.descendants(matching: .any).matching(identifier: "playbackStatus").firstMatch
        let playing = NSPredicate { _, _ in status.exists && status.label.contains("正在播放") }
        let expectation = XCTNSPredicateExpectation(predicate: playing, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 25), .completed)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 8))

        app.buttons["播放，网页播放测试影片"].tap()
        let webPlay = app.webViews.buttons["开始网页播放"]
        XCTAssertTrue(webPlay.waitForExistence(timeout: 12))
        webPlay.tap()
        XCTAssertTrue(app.webViews.staticTexts["网页影片正在播放"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testLiveSiteWhenReachable() throws {
        let app = XCUIApplication()
        app.launch()
        let hero = app.buttons["hero"]
        guard hero.waitForExistence(timeout: 18) else {
            throw XCTSkip("Live homepage requires website interaction or is unreachable from this runner.")
        }
        hero.tap()
        let status = app.descendants(matching: .any).matching(identifier: "playbackStatus").firstMatch
        let playing = NSPredicate { _, _ in status.exists && status.label.contains("正在播放") }
        let ready = XCTNSPredicateExpectation(predicate: playing, object: nil)
        guard XCTWaiter.wait(for: [ready], timeout: 15) == .completed else {
            throw XCTSkip("Live homepage opened. This film needs the website player or an interactive session.")
        }
    }
}
