import UIKit
import XCTest

class FlowUIBase: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    func launch(_ extras: [String] = [], language: String = "en") {
        app.terminate()
        let locales = ["en": "en_US", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "ja": "ja_JP"]
        app.launchArguments = ["-ui-testing", "-seed", "-reset", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", locales[language] ?? "en_US"] + extras
        app.launch()
    }

    func tap(_ id: String, scroll: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(identifier: id).firstMatch
        if scroll {
            _ = button.waitForExistence(timeout: 2)
            for _ in 0..<8 where !button.exists || !button.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(button.waitForExistence(timeout: 15), id, file: file, line: line)
        XCTAssertTrue(button.isHittable, id, file: file, line: line)
        button.tap()
    }

    func chooseAndConvert() {
        tap("home.photos")
        tap("seed.done")
        tap("home.convert")
    }

    func waitForResult() {
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.title").firstMatch.waitForExistence(timeout: 40))
    }
}

final class FlowUITests: FlowUIBase {
    func testDefaultJPGSaveToFilesAndReturnToRecent() {
        launch()
        chooseAndConvert()
        waitForResult()
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.count").firstMatch.label.contains("3"))
        tap("export.files")
        let filesApp = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let names = NSPredicate(format: "identifier IN %@ OR label IN %@",
                                ["Save", "Move", "Done"], ["Save", "Move", "保存", "移动", "存储"])
        let save = app.buttons.matching(names).firstMatch
        let systemSave = filesApp.buttons.matching(names).firstMatch
        let deadline = Date().addingTimeInterval(25)
        var saved = false
        while !saved, Date() < deadline {
            if save.exists, save.isHittable, save.isEnabled { save.tap(); saved = true }
            else if systemSave.exists, systemSave.isHittable { systemSave.tap(); saved = true }
            else if app.staticTexts.matching(identifier: "result.message").firstMatch.exists { saved = true }
            else { _ = save.waitForExistence(timeout: 1) }
        }
        XCTAssertTrue(saved, "Files 存储面板没出现保存按钮：\(app.debugDescription.prefix(1500))")
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.message").firstMatch.waitForExistence(timeout: 12))
        tap("result.home")
        tap("home.recent.0", scroll: true)
        waitForResult()
        XCTAssertTrue(app.buttons.matching(identifier: "export.photos").firstMatch.exists)
    }

    func testOrderedMultiPagePDF() {
        launch()
        tap("format.PDF")
        chooseAndConvert()
        waitForResult()
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.count").firstMatch.label.contains("3"))
        XCTAssertTrue(app.buttons.matching(identifier: "export.files").firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(identifier: "export.photos").firstMatch.exists)
    }

    func testPDFCanSkipFailedPagesOnlyAfterConfirmation() {
        launch(["-seed-failure"])
        tap("format.PDF")
        chooseAndConvert()
        waitForResult()
        XCTAssertFalse(app.buttons.matching(identifier: "export.files").firstMatch.exists)
        tap("result.confirmPDF", scroll: true)
        waitForResult()
        XCTAssertTrue(app.buttons.matching(identifier: "export.files").firstMatch.exists)
    }

    func testOnlyFailedItemsAreRetried() {
        launch(["-seed-failure"])
        chooseAndConvert()
        waitForResult()
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.count").firstMatch.label.contains("3"))
        tap("result.retry", scroll: true)
        waitForResult()
        XCTAssertTrue(app.staticTexts.matching(identifier: "result.count").firstMatch.label.contains("4"))
        XCTAssertFalse(app.buttons.matching(identifier: "result.retry").firstMatch.exists)
    }

    func testPresetPreviewsAndAppliesOnlyAfterConfirmation() {
        launch()
        tap("home.settings")
        tap("settings.import", scroll: true)
        let field = app.textFields.matching(identifier: "preset.code").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("IMGC1:HEIC:85")
        XCTAssertTrue(app.staticTexts.matching(identifier: "preset.detail").firstMatch.waitForExistence(timeout: 5))
        tap("preset.apply")
        let heic = app.buttons.matching(identifier: "format.HEIC").firstMatch
        XCTAssertTrue(heic.waitForExistence(timeout: 10))
        XCTAssertTrue(heic.isSelected)
        XCTAssertTrue(app.sliders.matching(identifier: "home.quality").firstMatch.exists)
    }
}

final class StoreScreens: FlowUIBase {
    func testStoreScreensInFourLanguages() {
        for language in ["en", "zh-Hans", "zh-Hant", "ja"] {
            launch(language: language)
            XCTAssertTrue(app.buttons.matching(identifier: "home.photos").firstMatch.waitForExistence(timeout: 12))
            shot(language, "01-home")
            chooseAndConvert()
            waitForResult()
            shot(language, "02-result")

            launch(["-shot-progress"], language: language)
            chooseAndConvert()
            XCTAssertTrue(app.buttons.matching(identifier: "work.cancel").firstMatch.waitForExistence(timeout: 15))
            shot(language, "03-batch")
            tap("work.cancel")
            waitForResult()
            tap("result.home")
            tap("home.settings")
            XCTAssertTrue(app.switches.matching(identifier: "settings.strip").firstMatch.waitForExistence(timeout: 10))
            shot(language, "04-privacy")

            launch(language: language)
            tap("format.PDF")
            chooseAndConvert()
            waitForResult()
            shot(language, "05-pdf-result")
        }
    }

    private func shot(_ language: String, _ scene: String) {
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.preferredRange = .standard
        format.scale = image.scale
        var size = image.size
        if Int((size.width * image.scale).rounded()) == 1320 { size = CGSize(width: 430, height: 932) }
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "store-\(language)-\(scene)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
