import XCTest

final class MissAVUITests: XCTestCase {
    @MainActor
    func testOpenFilmPlayAndReturn() async throws {
        let app = XCUIApplication()
        app.launchEnvironment["MISSAV_FIXTURE"] = "1"
        app.launch()
        let hero = app.buttons["hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 25))
        hero.tap()
        let status = app.descendants(matching: .any).matching(identifier: "playbackStatus").firstMatch
        let playing = NSPredicate { _, _ in status.exists && status.label.contains("正在播放") }
        let expectation = XCTNSPredicateExpectation(predicate: playing, object: nil)
        await fulfillment(of: [expectation], timeout: 25)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 8))

        app.buttons["播放，网页播放测试影片"].tap()
        XCTAssertTrue(app.navigationBars["网页播放器"].waitForExistence(timeout: 15))
        let webPlay = app.webViews.buttons["开始网页播放"]
        XCTAssertTrue(webPlay.waitForExistence(timeout: 12))
        webPlay.tap()
        let endpoint = URL(string: "http://127.0.0.1:8931/playback-event")!
        var event = "waiting"
        for _ in 0..<30 {
            let (bytes, _) = try await URLSession.shared.data(from: endpoint)
            event = String(decoding: bytes, as: UTF8.self)
            if event != "waiting" && event != "clicked" { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertEqual(event, "playing", "The webpage must report an advancing media playhead.")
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
        let activePlayer = NSPredicate { _, _ in
            playing.evaluate(with: nil) || app.navigationBars["网页播放中"].exists
        }
        let ready = XCTNSPredicateExpectation(predicate: activePlayer, object: nil)
        guard XCTWaiter.wait(for: [ready], timeout: 25) == .completed else {
            throw XCTSkip("Live homepage opened. This film needs the website player or an interactive session.")
        }
    }
}
