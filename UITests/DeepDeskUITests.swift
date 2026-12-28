import XCTest

/// Run on a fresh iOS simulator. No secrets, paid requests or data cleanup required.
final class DeepDeskUITests: XCTestCase {
    @MainActor
    func testCompactHistorySwipesAndToolbar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let newChat = app.buttons["newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 10))
        try XCTSkipIf(app.frame.width >= 600, "宽屏使用常驻历史侧栏")
        XCTAssertTrue(newChat.isHittable)
        XCTAssertGreaterThan(newChat.frame.midX, app.frame.midX)

        let search = app.textFields["historySearch"]
        app.swipeUp()
        XCTAssertFalse(search.exists)
        app.swipeLeft()
        XCTAssertFalse(search.exists)
        app.swipeRight()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let drawer = app.descendants(matching: .any)["historyDrawer"]
        XCTAssertTrue(drawer.textFields["historySearch"].exists)
        XCTAssertLessThan(search.frame.midX, app.frame.midX)
        XCTAssertFalse(drawer.buttons["新对话"].exists)
        // UIKit can keep the covered navigation bar in the accessibility tree.
        XCTAssertFalse(newChat.exists && newChat.isHittable)
        XCTAssertTrue(app.buttons["temporaryChat"].isHittable)
        let multiSelect = app.buttons["historySelect"]
        XCTAssertTrue(multiSelect.exists)
        XCTAssertGreaterThan(multiSelect.frame.midX, search.frame.midX)
        let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.45))
        outside.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.45)))
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))

        app.buttons["对话记录"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let inside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45))
        inside.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.45)))
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newChat.isHittable)

        app.buttons["对话记录"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newChat.isHittable)
    }

    @MainActor
    func testEmptyTrashOpensFromHistoryAndClosesWithoutLeavingIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let trash = app.buttons["trashButton"]
        if !trash.waitForExistence(timeout: 2) { app.buttons["对话记录"].tap() }
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        let close = app.buttons["closeTrash"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["回收站为空"].exists)
        XCTAssertFalse(app.buttons["emptyTrash"].isEnabled)
        XCTAssertFalse(app.buttons["deletePermanently"].exists)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields["historySearch"].isHittable)
    }

    @MainActor
    func testAttachmentPanelOpensWithoutSendingOrPromptingForPermissions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func item(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        let toggle = item("attachmentToggle")
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        for id in ["takePhoto", "photoLibrary", "pickFiles"] {
            XCTAssertTrue(item(id).waitForExistence(timeout: 5), id)
        }
        XCTAssertFalse(app.buttons["send"].isEnabled)
        XCTAssertFalse(item("uploadFiles").exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        toggle.tap()
        XCTAssertTrue(item("pickFiles").waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testSmartSearchToggleRequiresFlashAndResetsBetweenChatsAndLaunches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func item(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        let web = item("webToggle")
        let thinking = item("thinkingToggleButton")
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        XCTAssertEqual(web.label, "智能搜索")
        XCTAssertTrue(web.isEnabled)
        XCTAssertFalse(item("webOptions").exists)
        XCTAssertEqual(web.value as? String, "已关闭")
        let initialThinking = thinking.value as? String
        web.tap()
        XCTAssertEqual(web.value as? String, "已开启")
        XCTAssertEqual(thinking.value as? String, initialThinking)
        XCTAssertFalse(app.buttons["只读链接"].exists)
        XCTAssertFalse(app.buttons["关闭联网"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        web.tap()
        XCTAssertEqual(web.value as? String, "已关闭")

        thinking.tap()
        let changedThinking = initialThinking == "已开启" ? "已关闭" : "已开启"
        XCTAssertEqual(thinking.value as? String, changedThinking)
        XCTAssertEqual(web.value as? String, "已关闭")
        web.tap()
        XCTAssertEqual(thinking.value as? String, changedThinking)
        thinking.tap()
        XCTAssertEqual(web.value as? String, "已开启")

        item("modelMenu").tap()
        XCTAssertTrue(app.buttons["DeepSeek V4 Pro"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["API Key 与余额"].exists)
        app.buttons["DeepSeek V4 Pro"].tap()
        XCTAssertEqual(web.value as? String, "已关闭")
        XCTAssertFalse(web.isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        item("modelMenu").tap()
        app.buttons["DeepSeek Flash"].tap()
        XCTAssertTrue(web.isEnabled)
        XCTAssertEqual(web.value as? String, "已关闭")

        web.tap()
        XCTAssertEqual(web.value as? String, "已开启")
        app.buttons["newChat"].tap()
        XCTAssertEqual(web.value as? String, "已关闭")
        web.tap()
        XCTAssertEqual(web.value as? String, "已开启")
        app.terminate()
        app.launch()
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        XCTAssertEqual(web.value as? String, "已关闭")
    }

    @MainActor
    func testSettingsOpensWithEmptySecureFieldAndCloses() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let configure = app.buttons["configureKey"]
        XCTAssertTrue(configure.waitForExistence(timeout: 10))
        for title in ["合同审阅", "财报分析", "案情梳理", "会议纪要"] {
            XCTAssertTrue(app.buttons[title].exists, title)
        }
        configure.tap()
        let key = app.secureTextFields["api-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["保存密钥"].isEnabled)
        XCTAssertFalse(app.buttons["验证并查余额"].isEnabled)
        app.buttons["完成"].tap()
        XCTAssertTrue(configure.waitForExistence(timeout: 5))
    }

    @MainActor
    func testClosingSettingsWithUnsavedKeyRequiresConfirmation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let configure = app.buttons["configureKey"]
        XCTAssertTrue(configure.waitForExistence(timeout: 10))
        configure.tap()
        let key = app.secureTextFields["api-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("example")
        app.buttons["完成"].tap()
        let alert = app.alerts["放弃未保存的密钥？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["继续编辑"].tap()
        XCTAssertTrue(app.buttons["保存密钥"].isEnabled)
        app.buttons["完成"].tap()
        alert.buttons["放弃"].tap()
        XCTAssertTrue(configure.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMissingKeyKeepsDraftAfterSendAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        // Missing credentials route the regular send action to settings.
        // Never submit from a simulator that has a configured key.
        XCTAssertTrue(app.buttons["configureKey"].waitForExistence(timeout: 10))
        let prompt = app.descendants(matching: .any).matching(identifier: "prompt").firstMatch
        prompt.tap()
        prompt.typeText("123456")
        // The keyboard can finish inserting the last characters after the accessibility event.
        let typed = expectation(for: NSPredicate(format: "value == %@", "123456"), evaluatedWith: prompt)
        wait(for: [typed], timeout: 6)
        XCTAssertEqual(prompt.value as? String, "123456")
        app.buttons["send"].tap()
        XCTAssertTrue(app.secureTextFields["api-key"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.value as? String, "123456")

        app.terminate()
        app.launch()
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertEqual(prompt.value as? String, "123456")
        let newChat = app.buttons["newChat"]
        newChat.tap()
        let alert = app.alerts["放弃未发送的草稿？"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["取消"].tap()
        XCTAssertEqual(prompt.value as? String, "123456")
        newChat.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["继续"].tap()
        XCTAssertFalse(app.buttons["send"].isEnabled)
    }

    @MainActor
    func testTemporaryTemplateAndLocalRedaction() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let temporary = app.buttons["temporaryChat"]
        if !temporary.exists { app.buttons["对话记录"].tap() }
        XCTAssertTrue(app.textFields["historySearch"].waitForExistence(timeout: 5))
        temporary.tap()
        XCTAssertTrue(app.staticTexts["临时对话 · 离开即清除本机记录"].waitForExistence(timeout: 5))

        let template = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "合同审阅")).firstMatch
        XCTAssertTrue(template.waitForExistence(timeout: 5))
        template.tap()
        let prompt = app.descendants(matching: .any).matching(identifier: "prompt").firstMatch
        XCTAssertTrue((prompt.value as? String)?.contains("审阅以下合同") == true)
        prompt.tap()
        prompt.typeText(" reviewer@example.com ")
        let typed = expectation(for: NSPredicate(format: "value CONTAINS %@", "reviewer@example.com"), evaluatedWith: prompt)
        wait(for: [typed], timeout: 6)
        app.buttons["本机脱敏"].tap()
        XCTAssertTrue(app.navigationBars["脱敏预览"].waitForExistence(timeout: 5))
        app.buttons["应用"].tap()
        XCTAssertTrue(app.buttons["撤销脱敏"].waitForExistence(timeout: 5))
        XCTAssertTrue((prompt.value as? String)?.contains("[邮箱1]") == true)
        XCTAssertFalse((prompt.value as? String)?.contains("example.com") == true)

        app.terminate()
        app.launch()
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertFalse((prompt.value as? String)?.contains("审阅以下合同") == true)
        XCTAssertFalse((prompt.value as? String)?.contains("[邮箱1]") == true)
        XCTAssertFalse(app.staticTexts["临时对话 · 离开即清除本机记录"].exists)
    }
}
