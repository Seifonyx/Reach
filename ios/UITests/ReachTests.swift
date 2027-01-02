import XCTest

/// The real app on the simulator. "-demo" plays a short film from the PC's own encoder in place of a PC.
final class ReachTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func open(_ arguments: String...) -> XCUIApplication { let a = XCUIApplication(); a.launchArguments = arguments; a.launch(); return a }
    // A view that takes typing counts as a text view.
    private func screen(_ a: XCUIApplication) -> XCUIElement { a.textViews["desk"] }
    private func said(_ a: XCUIApplication) -> String { screen(a).value as? String ?? "" }
    private func wait(_ what: String, _ a: XCUIApplication, _ has: @escaping (String) -> Bool) {
        let end = Date() + 8
        while Date() < end { if has(said(a)) { return }; usleep(200_000) }
        XCTFail("\(what): \(said(a))")
    }

    func testPairing() {
        let a = open("-fresh"), code = a.textFields["code"]
        XCTAssert(code.waitForExistence(timeout: 20)); XCTAssertFalse(a.buttons["pair"].isEnabled)
        code.tap(); code.typeText("abcdefgh")
        XCTAssertEqual(code.value as? String, "ABCD-EFGH")
        code.typeText("jkmn2345")
        for _ in 0..<2 {        // in one rush, and nothing may get lost
            code.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16))
            code.typeText("abcdefghjkmn2345"); XCTAssertEqual(code.value as? String, "ABCD-EFGH-JKMN-2345")
        }
        XCTAssert(a.buttons["pair"].isEnabled); shot("1 pairing")
    }

    func testScreen() {
        let a = open("-demo", "-screen"), desk = screen(a)
        XCTAssert(desk.waitForExistence(timeout: 20))
        wait("the film is decoded", a) { s in (s.components(separatedBy: "shown ").last?.split(separator: ",").first).flatMap { Int($0) } ?? 0 > 40 }
        shot("2 upright")
        XCTAssertFalse(a.buttons["open"].exists, "the page behind the screen can't be reached")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1)
        shot("3 sideways")
        desk.coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.4)).tap(); wait("a tap clicks", a) { $0.hasSuffix("click") }
        desk.coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.3)).press(forDuration: 0.7, thenDragTo: desk.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.5)))
        wait("hold and move drags", a) { $0.contains("down") && $0.hasSuffix("up") }
        desk.pinch(withScale: 2.5, velocity: 2); wait("two fingers zoom", a) { !$0.hasPrefix("zoom 1.0") }
        shot("4 zoomed")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
        XCTAssert(a.buttons["Use finger"].isSelected); a.buttons["Use mouse"].tap(); XCTAssert(a.buttons["Use mouse"].isSelected); sleep(1); shot("4b mouse")
        func place() -> String { said(a).components(separatedBy: "at ").last?.components(separatedBy: ",").first ?? "" }
        let before = place(); XCTAssert(before != "" && before != "nowhere", "the pointer is there: \(said(a))")
        desk.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.5)).press(forDuration: 0.2, thenDragTo: desk.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.6))); wait("a finger moves the pointer", a) { $0.contains("glide") }
        XCTAssertNotEqual(place(), before, "the pointer went along"); XCTAssertNotEqual(place(), "nowhere"); shot("4c mouse moved")
        a.buttons["Use finger"].tap()
        a.buttons["Keyboard"].tap()
        XCTAssert(a.buttons["key Ctrl"].waitForExistence(timeout: 8)); a.buttons["key Ctrl"].tap(); shot("5 keyboard")
        XCTAssert(a.buttons["key Ctrl"].isSelected)
        a.buttons["key Esc"].tap(); wait("keys arrive", a) { $0.contains("key17") && $0.hasSuffix("key27") }
        XCTAssertFalse(a.buttons["key Ctrl"].isSelected, "Ctrl is let go after one key")
        a.buttons["Tools"].tap(); XCTAssert(a.buttons["do Undo"].waitForExistence(timeout: 5)); sleep(1); shot("6 tools")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("7 tools sideways"); XCUIDevice.shared.orientation = .portrait; sleep(1)
        a.buttons["Switch window"].tap(); XCTAssert(a.staticTexts["Discover Weekly"].waitForExistence(timeout: 5)); shot("8 windows")
        a.buttons["Done"].tap(); a.buttons["Back to Reach"].tap(); XCTAssert(a.buttons["open"].waitForExistence(timeout: 5)); sleep(1); shot("18 back")
        a.buttons["open"].tap(); XCTAssert(desk.waitForExistence(timeout: 5)); XCTAssertNotEqual(place(), "nowhere", "the pointer is still there the second time")
    }

    func testLocked() {
        let a = open("-demo", "-screen", "-locked"); XCTAssert(a.buttons["Unlock"].waitForExistence(timeout: 20)); sleep(1); shot("9 locked")
        XCTAssertFalse(a.buttons["open"].exists || a.buttons["settings"].exists, "the first page can't be reached"); XCTAssertFalse(screen(a).exists || a.buttons["Tools"].exists, "the PC's screen can't be reached")
    }
    func testHome() {
        let a = open("-demo"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); sleep(1); shot("10 home")
        XCTAssertEqual(a.otherElements["sound check"].value as? String, "sound right", "the PC's AAC is decoded")
        a.swipeUp(); sleep(1); shot("11 home below"); a.buttons["all apps"].tap()
        let find = a.searchFields.firstMatch; XCTAssert(find.waitForExistence(timeout: 5)); shot("12 apps"); find.tap(); find.typeText("rock")
        XCTAssert(a.buttons["Rocket League"].waitForExistence(timeout: 5)); XCTAssertFalse(a.buttons["Spotify"].exists)
    }
    func testFiles() {
        let a = open("-demo"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); a.swipeUp()
        a.buttons["files"].tap(); XCTAssert(a.staticTexts["Data (D:)"].waitForExistence(timeout: 5)); sleep(1); shot("13 places"); a.navigationBars.buttons.firstMatch.tap()
        XCTAssert(a.buttons["folder Downloads"].waitForExistence(timeout: 5)); a.buttons["folder Downloads"].tap(); XCTAssert(a.staticTexts["Semester plan.pdf"].waitForExistence(timeout: 5)); sleep(1); shot("14 files")
        a.buttons["send"].tap(); XCTAssert(a.buttons["Photos and videos"].waitForExistence(timeout: 5)); shot("15 send")
    }
    func testStrip() {          // straight from the first page into a window that is open on the PC
        let a = open("-demo"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); a.buttons["Downloads"].firstMatch.tap(); XCTAssert(screen(a).waitForExistence(timeout: 5))
    }
    func testSettings() {
        let a = open("-demo"); XCTAssert(a.buttons["settings"].waitForExistence(timeout: 20)); a.buttons["settings"].tap()
        XCTAssert(a.switches["Ask for Face ID"].waitForExistence(timeout: 5)); sleep(1); shot("16 settings")
        a.buttons["What the gestures do"].tap(); sleep(1); shot("17 gestures")
    }
}
