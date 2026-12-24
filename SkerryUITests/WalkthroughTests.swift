import XCTest

/// 用演示数据走一遍主要页面：能打开、有内容、操作有反应。
final class WalkthroughTests: XCTestCase {
    @MainActor func testMainPages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        XCTAssertTrue(app.staticTexts["要处理的"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["过去 24 小时的请求"].exists || app.otherElements.containing(NSPredicate(format: "label CONTAINS '过去 24 小时的请求'")).firstMatch.exists)

        app.tabBars.buttons["域名"].tap()
        let zone = app.cells.containing(NSPredicate(format: "label CONTAINS 'example.net'")).firstMatch
        XCTAssertTrue(zone.waitForExistence(timeout: 5))
        app.cells.containing(NSPredicate(format: "label CONTAINS 'example.com'")).firstMatch.tap()

        // 开攻击防护，按钮要变成选中，再关掉。
        let shield = app.buttons["攻击防护"].firstMatch
        XCTAssertTrue(shield.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: shield)
        waitForExpectations(timeout: 5)
        shield.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: shield)
        waitForExpectations(timeout: 5)
        shield.tap()

        app.buttons["DNS 记录"].firstMatch.tap()
        let record = app.buttons.containing(NSPredicate(format: "label CONTAINS 'ssh'")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))

        // 删除能撤销。
        record.swipeLeft()
        app.buttons["删除"].firstMatch.tap()
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 3))

        app.buttons["添加记录"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["添加记录"].waitForExistence(timeout: 5))
    }

    @MainActor func testWelcomeLeadsToSignIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenWelcome", "NO", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let next = app.buttons["继续"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: next)
        waitForExpectations(timeout: 5)
        let demo = app.buttons["先用演示数据逛逛"]
        XCTAssertTrue(demo.exists)
        // 主次两颗按钮一样大。
        XCTAssertEqual(next.frame.width, demo.frame.width, accuracy: 0.5, "\(next.frame) \(demo.frame)")
        XCTAssertEqual(next.frame.height, demo.frame.height, accuracy: 0.5, "\(next.frame) \(demo.frame)")
    }
}
