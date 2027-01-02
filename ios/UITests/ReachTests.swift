import XCTest

/// The real app on the simulator. "-demo" plays a short film from the PC's own encoder in place of a PC.
final class ReachTests: XCTestCase {
    override func setUp() { continueAfterFailure = true; XCUIDevice.shared.orientation = .portrait }

    private func shot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func open(_ arguments: String...) -> XCUIApplication { let a = XCUIApplication(); a.launchArguments = arguments; a.launch(); return a }
    // A view that takes typing counts as a text view.
    private func screen(_ a: XCUIApplication) -> XCUIElement { a.textViews["desk"] }
    private func any(_ a: XCUIApplication, _ id: String) -> XCUIElement { a.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func said(_ a: XCUIApplication) -> String { screen(a).value as? String ?? "" }
    private func place(_ a: XCUIApplication) -> String { said(a).components(separatedBy: "at ").last?.components(separatedBy: ",").first ?? "" }
    private func wait(_ what: String, _ a: XCUIApplication, _ has: @escaping (String) -> Bool) {
        let end = Date() + 8
        while Date() < end { if has(said(a)) { return }; usleep(200_000) }
        XCTFail("\(what): \(said(a))")
    }
    private func at(_ e: XCUIElement, _ x: Double, _ y: Double) -> XCUICoordinate { e.coordinate(withNormalizedOffset: .init(dx: x, dy: y)) }

    func testFirstPC() {
        let a = open("-fresh"); XCTAssert(a.buttons["pair first"].waitForExistence(timeout: 20)); sleep(1); shot("01 no PC yet")
        a.buttons["pair first"].tap(); XCTAssert(a.buttons["key A"].waitForExistence(timeout: 5)); sleep(1); shot("02 code empty")
        for c in "ABCDEFGH" { a.buttons["key \(c)"].tap() }
        XCTAssertEqual(any(a, "code").value as? String, "ABCD-EFGH")
        a.buttons["key Delete"].tap(); for c in "JKMN234" { a.buttons["key \(c)"].tap() }
        XCTAssertEqual(any(a, "code").value as? String, "ABCD-EFGJ-KMN2-34"); shot("03 code")
    }

    func testHome() {
        let a = open("-demo"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); sleep(2); shot("04 home")
        XCTAssertEqual(any(a, "sound check").value as? String, "sound right", "the PC's AAC is decoded")
        a.buttons["Mute"].firstMatch.tap(); sleep(1); shot("05 muted"); a.buttons["Mute"].firstMatch.tap()
        a.buttons["open Living room"].tap(); XCTAssert(a.buttons["again"].waitForExistence(timeout: 5)); sleep(1); shot("06 no answer"); a.buttons["again"].tap(); sleep(1)
        a.buttons["more Gaming PC"].tap(); XCTAssert(a.buttons["remove"].waitForExistence(timeout: 5)); sleep(1); shot("07 one PC")
        a.buttons["do Put on the top shelf"].tap(); sleep(1); XCTAssertEqual(a.buttons["open"].label, "Open Gaming PC"); shot("08 another on top")
        a.buttons["more Study PC"].tap(); XCTAssert(a.buttons["remove"].waitForExistence(timeout: 5)); a.buttons["remove"].tap()
        let sure = a.buttons["Remove"].firstMatch; XCTAssert(sure.waitForExistence(timeout: 5)); sure.tap()
        XCTAssert(a.buttons["open Study PC"].waitForNonExistence(timeout: 5)); a.swipeUp(); sleep(1); shot("09 home below")
    }

    func testMovement() {
        let a = open("-demo", "-slow"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); sleep(1)
        a.buttons["open"].tap(); shot("10 opening a"); usleep(500_000); shot("10 opening b"); sleep(1); shot("10 opening c")
    }

    func testLaptop() {
        let a = open("-demo"), desk = screen(a); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); sleep(1)
        a.buttons["open"].tap(); XCTAssert(desk.waitForExistence(timeout: 5)); XCTAssert(a.buttons["open"].waitForNonExistence(timeout: 5), "the page behind the screen can't be reached")
        wait("the film is decoded", a) { s in (s.components(separatedBy: "shown ").last?.split(separator: ",").first).flatMap { Int($0) } ?? 0 > 40 }; shot("11 trackpad")
        let pad = any(a, "pad"), before = place(a); XCTAssert(before != "" && before != "nowhere", "the pointer is there: \(said(a))")
        at(pad, 0.3, 0.5).press(forDuration: 0.15, thenDragTo: at(pad, 0.6, 0.6)); wait("a finger moves the pointer", a) { $0.contains("glide") }
        XCTAssertNotEqual(place(a), before, "the pointer went along"); at(pad, 0.5, 0.4).tap(); wait("a tap clicks", a) { $0.hasSuffix("click") }; shot("12 mouse moved")
        at(desk, 0.5, 0.5).doubleTap(); wait("two taps zoom in", a) { $0.hasPrefix("zoom 2.4") }; shot("13 zoomed")
        at(desk, 0.5, 0.5).doubleTap(); wait("and out again", a) { $0.hasPrefix("zoom 1.0") }
        desk.pinch(withScale: 2.2, velocity: 2); wait("two fingers zoom", a) { !$0.hasPrefix("zoom 1.0") }
        a.buttons["Louder"].tap(); XCTAssert(any(a, "volume").waitForExistence(timeout: 1)); shot("14 volume"); sleep(2)
        a.buttons["window Downloads"].tap(); sleep(1); XCTAssert(a.buttons["window Downloads"].isSelected); shot("15 other window")
        a.buttons["back"].tap(); XCTAssert(a.buttons["open"].waitForExistence(timeout: 5)); sleep(1); shot("16 back"); XCTAssertFalse(desk.exists)
        a.buttons["open"].tap(); XCTAssert(desk.waitForExistence(timeout: 5)); XCTAssertNotEqual(place(a), "nowhere", "the pointer is still there the second time")
    }

    func testKeyboard() {
        let a = open("-demo", "-screen"); XCTAssert(screen(a).waitForExistence(timeout: 20)); a.buttons["tab Keyboard"].tap()
        XCTAssert(a.buttons["key q"].waitForExistence(timeout: 5)); sleep(1); shot("20 keyboard")
        a.buttons["key h"].tap(); wait("letters arrive", a) { $0.hasSuffix("typed") }
        a.buttons["key Ctrl"].tap(); XCTAssert(a.buttons["key Ctrl"].isSelected); shot("21 ctrl")
        a.buttons["key c"].tap(); wait("with Ctrl it is the key", a) { $0.hasSuffix("key17 key67") }; XCTAssertFalse(a.buttons["key Ctrl"].isSelected, "Ctrl is let go after one key")
        a.buttons["key Shift"].tap(); shot("22 shift"); a.buttons["key Shift"].tap()
        a.buttons["key Esc"].tap(); wait("esc", a) { $0.hasSuffix("key27") }
        let stick = any(a, "stick"), before = place(a); at(stick, 0.5, 0.5).press(forDuration: 0.3, thenDragTo: at(stick, 3, 0.5)); wait("the red dot moves the pointer", a) { _ in self.place(a) != before }
        a.buttons["key ?#+"].tap(); XCTAssert(a.buttons["key @"].waitForExistence(timeout: 5)); shot("23 signs"); a.buttons["key Up"].tap(); wait("up", a) { $0.hasSuffix("key38") }
        a.buttons["key iPhone keyboard"].tap(); XCTAssert(a.buttons["key Hide keyboard"].waitForExistence(timeout: 8)); sleep(1); shot("24 iPhone keyboard")
        a.buttons["key Hide keyboard"].tap(); XCTAssert(a.buttons["key Hide keyboard"].waitForNonExistence(timeout: 5))
    }

    func testPanels() {
        let a = open("-demo", "-screen"); XCTAssert(screen(a).waitForExistence(timeout: 20))
        a.buttons["tab Apps"].tap(); XCTAssert(a.buttons["app Brave"].waitForExistence(timeout: 5)); sleep(1); shot("30 apps")
        let find = a.textFields["find"]; find.tap(); find.typeText("rock"); XCTAssert(a.buttons["app Rocket League"].waitForExistence(timeout: 5)); XCTAssertFalse(a.buttons["app Spotify"].exists); sleep(1); shot("31 find")
        XCTAssert(a.buttons["app Rocket League"].isHittable, "what was found lies above the keyboard"); a.buttons["app Rocket League"].tap(); sleep(1)
        a.buttons["tab Files"].tap(); XCTAssert(a.buttons["folder Downloads"].waitForExistence(timeout: 5)); sleep(1); shot("32 places")
        a.buttons["folder Downloads"].tap(); XCTAssert(a.buttons["folder Semester plan.pdf"].waitForExistence(timeout: 5)); sleep(1); shot("33 folder")
        a.buttons["send"].tap(); XCTAssert(a.buttons["send photos"].waitForExistence(timeout: 5)); sleep(1); shot("34 send"); at(a.windows.firstMatch, 0.5, 0.1).tap(); sleep(1)
        a.buttons["Power"].tap(); XCTAssert(a.buttons["do Sleep"].waitForExistence(timeout: 5)); sleep(1); shot("35 power")
        a.buttons["do Shut down"].tap(); sleep(1); shot("36 sure")
    }

    func testSideways() {
        let a = open("-demo", "-screen"), desk = screen(a); XCTAssert(desk.waitForExistence(timeout: 20)); XCUIDevice.shared.orientation = .landscapeLeft; sleep(2); shot("40 sideways")
        XCTAssert(a.buttons["Use mouse"].exists); at(desk, 0.4, 0.4).tap(); wait("a tap clicks", a) { $0.hasSuffix("click") }
        at(desk, 0.4, 0.3).press(forDuration: 0.7, thenDragTo: at(desk, 0.6, 0.5)); wait("hold and move drags", a) { $0.contains("down") && $0.hasSuffix("up") }
        a.buttons["Zoom in"].tap(); wait("zoom", a) { $0.hasPrefix("zoom 2.4") }; shot("41 sideways zoomed"); a.buttons["Zoom out"].tap(); wait("zoom out", a) { $0.hasPrefix("zoom 1.0") }
        a.buttons["Use mouse"].tap(); let before = place(a); at(desk, 0.3, 0.5).press(forDuration: 0.15, thenDragTo: at(desk, 0.5, 0.6)); wait("slides", a) { _ in self.place(a) != before }
        a.buttons["Keyboard"].tap(); XCTAssert(a.buttons["key Ctrl"].waitForExistence(timeout: 8)); sleep(1); shot("42 sideways keyboard"); a.buttons["Keyboard"].tap()
        a.buttons["Use finger"].tap(); XCUIDevice.shared.orientation = .portrait; sleep(2); shot("43 upright again")
    }

    func testLocked() {
        let a = open("-demo", "-screen", "-locked"); XCTAssert(a.buttons["Unlock"].waitForExistence(timeout: 20)); sleep(1); shot("50 locked")
        XCTAssertFalse(a.buttons["open"].exists || a.buttons["tab Settings"].exists, "the first page can't be reached"); XCTAssertFalse(screen(a).exists || any(a, "pad").exists, "the PC's screen can't be reached")
    }
    func testFilesAndSettings() {
        let a = open("-demo"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); a.buttons["tab Files"].tap()
        XCTAssert(a.buttons["file Titration.xlsx"].waitForExistence(timeout: 5)); sleep(1); shot("60 files")
        a.buttons["tab Settings"].tap(); XCTAssert(a.switches["Ask for Face ID"].waitForExistence(timeout: 5)); sleep(1); shot("61 settings"); a.swipeUp(); sleep(1); shot("62 settings below")
        a.buttons["What the gestures do"].tap(); sleep(1); shot("63 gestures")
    }
    /// The smallest and plainest: one PC, and its apps on the shelf below.
    func testOne() {
        let a = open("-demo", "-one"); XCTAssert(a.buttons["open"].waitForExistence(timeout: 20)); sleep(1); shot("70 one PC")
        a.buttons["start Brave"].tap(); XCTAssert(screen(a).waitForExistence(timeout: 5))
    }
}
