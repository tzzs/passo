import XCTest

@MainActor
final class PassoUITests: XCTestCase {

    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // -uitest skips first-launch onboarding for a deterministic start.
        app.launchArguments = ["-uitest", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    func testPrimaryScreensAndEnglishNavigation() throws {
        snap("home_upcoming")
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        XCTAssertTrue(app.buttons["achievementEntry"].waitForExistence(timeout: 3))
        snap("settings")
        app.buttons["achievementEntry"].tap()
        XCTAssertTrue(app.staticTexts["achievementLevel"].waitForExistence(timeout: 3))
        snap("achievements")

        app.terminate()
        app.launchArguments = ["-uitest", "-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Tickets"].waitForExistence(timeout: 5))
        let all = app.buttons["segment.全部"]
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        XCTAssertEqual(all.label, "All")
        let upcoming = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        XCTAssertTrue(upcoming.waitForExistence(timeout: 3))
        all.tap()
        XCTAssertTrue(app.textFields["ticketSearchField"].waitForExistence(timeout: 4))
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: upcoming)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
        XCTAssertTrue(all.isSelected)
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 3))
        // Wait beyond the segment/card transition before visual evidence.
        sleep(1)
        snap("english_timeline")
    }

    func testReopeningPersistedReminderDoesNotTriggerScheduling() throws {
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-empty", "-uitest-reminder", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let card = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        card.tap()
        let toggle = app.switches["detailReminderToggle"]
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "1", "Existing reminder remains enabled without a new user intent")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
                       "Viewing a saved reminder must not request permission")
        snap("persisted_reminder")
    }

    func testPhotoPickerSyntheticFixture() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PASSO_PHOTO_QA"] == "1",
                          "Requires a dedicated simulator with one synthetic fixture in Photos")
        app.terminate()
        let arguments = ["-uitest", "-uitest-empty", "-uitest-photo-qa", "-AppleLanguages", "(zh-Hans)"]
        app.launchArguments = arguments + ["-uitest-reset-photo-qa"]
        app.launch()
        app.buttons["importMenu"].tap()
        app.buttons["从相册导入"].tap()
        let open = app.buttons["打开相册"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        snap("photo_import")
        open.tap()
        // Photos picker is a system-owned remote sheet. Capture it for evidence.
        sleep(2)
        snap("photo_picker")
        // Select only the known synthetic blue swatch. This remains stable
        // when the stock Photos-share fixture is also in the dedicated library.
        // The remote picker may expose no accessible photo cells.
        let pickerShot = XCUIScreen.main.screenshot().image
        guard let point = syntheticBluePhotoPoint(in: pickerShot) else {
            XCTFail("The verified blue QA fixture is not visible; refusing to select another photo")
            return
        }
        app.coordinate(withNormalizedOffset: point).tap()
        sleep(2)
        snap("photo_after_selection")
        let confirm = app.staticTexts["confirmInfoTitle"]
        let confirmed = confirm.waitForExistence(timeout: 15)
        if !confirmed {
            snap("photo_selection_failure")
            print("Photo QA app frame: \(app.frame)\n\(app.debugDescription)")
        }
        XCTAssertTrue(confirmed)
        XCTAssertTrue(app.staticTexts["manualRecognitionNotice"].exists,
                      "Unrecognized photo must open manual confirmation rather than discard source")
        snap("photo_manual_confirmation")
        let scroll = app.scrollViews.firstMatch
        let custom = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "添加自定义字段")).firstMatch
        for _ in 0..<5 {
            if custom.isHittable && custom.frame.maxY < app.buttons["添加到 Wallet"].frame.minY { break }
            scroll.swipeUp()
        }
        snap("photo_bottom_controls")
        if !custom.exists { print(app.debugDescription) }
        XCTAssertTrue(custom.isHittable, "Last form control must remain reachable above sticky actions")
        XCTAssertLessThan(custom.frame.maxY, app.buttons["添加到 Wallet"].frame.minY)
        custom.tap()
        XCTAssertTrue(app.navigationBars["添加字段"].waitForExistence(timeout: 3))
        let fieldLabel = app.textFields["例：取票码、座位区域"]
        let fieldValue = app.textFields["填写内容"]
        fieldLabel.tap()
        fieldLabel.typeText("QA field")
        fieldValue.tap()
        fieldValue.typeText("QA value")
        app.buttons["添加"].tap()
        XCTAssertTrue(app.textFields["QA field"].waitForExistence(timeout: 4))
        let title = app.textFields["活动名称"]
        for _ in 0..<5 {
            if title.isHittable { break }
            scroll.swipeDown()
        }
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        if let value = title.value as? String {
            title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        title.typeText("QA imported photo")
        app.buttons["仅保存到票夹"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 6), .completed)
        app.terminate()
        app.launchArguments = arguments
        app.launch()
        app.buttons["segment.全部"].tap()
        XCTAssertTrue(app.staticTexts["QA imported photo"].firstMatch.waitForExistence(timeout: 4))
        snap("photo_saved_reopened")
    }

    /// Sample the uniform interior of the known #466182 blue QA swatch in
    /// the stock picker screenshot. Only run inside the dedicated QA test.
    private func syntheticBluePhotoPoint(in screenshot: UIImage) -> CGVector? {
        guard let image = screenshot.cgImage else { return nil }
        func matches(x: CGFloat, y: CGFloat) -> Bool {
            let rect = CGRect(x: Int(x * CGFloat(image.width)), y: Int(y * CGFloat(image.height)), width: 1, height: 1)
            guard let cropped = image.cropping(to: rect) else { return false }
            var pixel = [UInt8](repeating: 0, count: 4)
            let success = pixel.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            return success && abs(Int(pixel[0]) - 70) <= 8 && abs(Int(pixel[1]) - 97) <= 8 && abs(Int(pixel[2]) - 130) <= 8
        }
        for y in stride(from: CGFloat(0.26), through: 0.66, by: 0.02) {
            for x in [CGFloat(1.0 / 6.0), 0.5, CGFloat(5.0 / 6.0)] {
                let offsets: [(CGFloat, CGFloat)] = [(0, 0), (-0.035, 0), (0.035, 0), (0, -0.02), (0, 0.02)]
                if offsets.allSatisfy({ matches(x: x + $0.0, y: y + $0.1) }) {
                    return CGVector(dx: x, dy: y)
                }
            }
        }
        return nil
    }

    func testAchievementCenterAndLiveUnlock() throws {
        // A fresh in-memory ticket store and ledger; no real app data is touched.
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-empty", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let menu = app.buttons["importMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.tap()
        app.buttons["手动新建"].tap()
        let save = app.buttons["仅保存到票夹"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()
        let banner = app.buttons["achievementUnlockBanner"]
        let tappable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: banner)
        XCTAssertEqual(XCTWaiter.wait(for: [tappable], timeout: 8), .completed, "First manual ticket should show a tappable live achievement after confirmation closes")
        banner.tap()
        XCTAssertTrue(app.staticTexts["achievementLevel"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["起步"].exists)
        XCTAssertTrue(app.staticTexts["初次收藏"].exists)
        XCTAssertFalse(banner.exists, "A displayed banner should not repeat")
    }

    /// This is an isolated queue/UI fixture, not an assertion of real App Group
    /// sharing. It exercises cold-launch, interruption, save, and reopen.
    func testShareQueueRecoveryAcrossColdLaunches() throws {
        app.terminate()
        let arguments = ["-uitest", "-uitest-share-fixture", "-AppleLanguages", "(zh-Hans)"]
        app.launchArguments = arguments + ["-uitest-reset-share-fixture"]
        app.launch()

        let confirm = app.staticTexts["confirmInfoTitle"]
        let title = app.textFields["活动名称"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Synthetic Film Ticket")

        // Termination before save must not remove the first queued item.
        app.terminate()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Synthetic Film Ticket")
        app.buttons["仅保存到票夹"].tap()

        let second = NSPredicate(format: "value == %@", "Synthetic Web Ticket")
        let secondTitle = XCTNSPredicateExpectation(predicate: second, object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [secondTitle], timeout: 8), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Synthetic Web Ticket")
        app.buttons["仅保存到票夹"].tap()

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 8), .completed)
        for _ in 0..<2 {
            app.terminate()
            app.launch()
            let all = app.buttons["segment.全部"]
            XCTAssertTrue(all.waitForExistence(timeout: 3))
            all.tap()
            XCTAssertTrue(app.staticTexts["Synthetic Film Ticket"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertTrue(app.staticTexts["Synthetic Web Ticket"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertFalse(confirm.exists)
        }
    }

    /// Optional real-system Share extension test. The companion fixture app is
    /// installed only by the dedicated QA script on a disposable simulator.
    func testRealSystemShareFixture() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PASSO_SYSTEM_SHARE_QA"] == "1",
                          "Run the dedicated system share QA script with an isolated simulator")
        let host = XCUIApplication(bundleIdentifier: "com.passo.qa.sharefixture")
        app.terminate()
        host.launch()
        func share(_ id: String) throws {
            let button = host.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            let extensionIcon = host.buttons["Passo"].firstMatch
            if extensionIcon.waitForExistence(timeout: 3), extensionIcon.isHittable {
                extensionIcon.tap()
            } else {
                // The independent host has a known iPhone 17 simulator layout.
                // The system sharing view may be remote and omit AX labels:
                // record the sheet and tap the verified Passo icon position.
                snap("real_share_sheet")
                host.coordinate(withNormalizedOffset: CGVector(dx: 0.39, dy: 0.75)).tap()
            }
            let done = host.buttons["完成"].firstMatch
            let englishDone = host.buttons["Done"].firstMatch
            if done.waitForExistence(timeout: 8), done.isHittable { done.tap() }
            else if englishDone.exists, englishDone.isHittable { englishDone.tap() }
            else {
                snap("real_share_extension")
                XCTFail("The share extension completion button was not accessible")
                return
            }
        }
        try share("shareImage")
        try share("shareURL")
        let args = ["-uitest", "-uitest-system-share", "-AppleLanguages", "(zh-Hans)"]
        app.launchArguments = args + ["-uitest-reset-system-share"]
        app.launch()
        let confirm = app.staticTexts["confirmInfoTitle"]
        let title = app.textFields["活动名称"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertTrue((title.value as? String ?? "").lowercased().contains("synthetic image"))
        app.terminate()
        app.launchArguments = args
        app.launch()
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertTrue((title.value as? String ?? "").lowercased().contains("synthetic image"))
        app.buttons["仅保存到票夹"].tap()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "通用"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 8), .completed)
        title.tap()
        if let value = title.value as? String {
            title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        title.typeText("QA URL ticket")
        app.buttons["仅保存到票夹"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 8), .completed)
        app.terminate()
        app.launch()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2))
    }

    /// 卡包 tab — membership card grid.
    func testCardsTab() throws {
        app.tabBars.buttons["卡包"].tap()
        sleep(1)
        snap("cards_tab")
        XCTAssertTrue(app.staticTexts["卡包"].exists)
    }

    /// 票据 · 全部 timeline via segment (stable accessibility id).
    func testAllTimeline() throws {
        let allSegment = app.buttons["segment.全部"]
        XCTAssertTrue(allSegment.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(allSegment.frame.height, 44, "Inactive segment should have a real minimum touch target")
        allSegment.tap()
        sleep(1)
        snap("all_timeline")
    }

    func testTopSegmentsStayReachableAndContentDoesNotOverlap() throws {
        let upcoming = app.buttons["segment.即将"]
        let all = app.buttons["segment.全部"]
        let card = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        let search = app.textFields["ticketSearchField"]
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        XCTAssertTrue(upcoming.isSelected)
        XCTAssertGreaterThanOrEqual(upcoming.frame.height, 44)
        XCTAssertGreaterThanOrEqual(all.frame.height, 44)
        let topY = all.frame.midY
        snap("tabs_upcoming")

        all.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertFalse(card.exists, "The outgoing pile must not remain in the timeline")
        XCTAssertTrue(all.isSelected)
        XCTAssertFalse(upcoming.isSelected)
        XCTAssertEqual(all.frame.midY, topY, accuracy: 2)
        snap("tabs_all_immediate")
        app.scrollViews.firstMatch.swipeUp()
        XCTAssertTrue(upcoming.isHittable, "The segment stays visible when the timeline scrolls")
        XCTAssertEqual(all.frame.midY, topY, accuracy: 2)
        snap("tabs_all_scrolled")

        upcoming.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertFalse(search.exists)
        XCTAssertTrue(upcoming.isSelected)
        all.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("no match QA 93821")
        let reset = app.buttons["walletNoResults.action"]
        XCTAssertTrue(reset.waitForExistence(timeout: 4), "Search misses are not an empty library")
        XCTAssertGreaterThanOrEqual(reset.frame.height, 44)

        // Switch with the keyboard up, then return to the preserved query.
        upcoming.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertFalse(search.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        all.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertEqual(search.value as? String, "no match QA 93821")
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        snap("tabs_no_results")
        reset.tap()
        XCTAssertFalse(reset.exists)
        XCTAssertTrue(app.staticTexts["今天"].waitForExistence(timeout: 3))
        snap("tabs_filters_reset")

        let menu = app.buttons["walletTypeMenu"]
        let movie = app.buttons["walletTypeFilter.movie"]
        let allTypes = app.buttons["walletTypeFilter.all"]
        if menu.exists {
            XCTAssertTrue(menu.isHittable)
            XCTAssertGreaterThanOrEqual(menu.frame.height, 44)
            menu.tap()
            let movieOption = app.buttons["电影"].firstMatch
            XCTAssertTrue(movieOption.waitForExistence(timeout: 3))
            movieOption.tap()
            XCTAssertFalse(app.staticTexts["G1234"].exists)
            XCTAssertEqual(menu.value as? String, "电影")
            upcoming.tap()
            XCTAssertTrue(card.waitForExistence(timeout: 3))
            all.tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 3))
            XCTAssertEqual(menu.value as? String, "电影", "Selection survives switching")
            menu.tap()
            let allOption = app.buttons["全部"].firstMatch
            XCTAssertTrue(allOption.waitForExistence(timeout: 3))
            allOption.tap()
            XCTAssertEqual(menu.value as? String, "全部")
            XCTAssertTrue(app.staticTexts["G1234"].waitForExistence(timeout: 3))
            snap("accessible_filter_restored")
        } else {
            XCTAssertTrue(movie.isHittable)
            XCTAssertGreaterThanOrEqual(movie.frame.height, 44)
            movie.tap()
            XCTAssertTrue(movie.isSelected)
            XCTAssertFalse(allTypes.isSelected)
            XCTAssertFalse(app.staticTexts["G1234"].exists)
            upcoming.tap()
            XCTAssertTrue(card.waitForExistence(timeout: 3))
            all.tap()
            XCTAssertTrue(movie.waitForExistence(timeout: 3))
            XCTAssertTrue(movie.isSelected, "Ticket type selection is retained when switching modes")
            allTypes.tap()
            XCTAssertTrue(allTypes.isSelected)
            XCTAssertTrue(app.staticTexts["G1234"].waitForExistence(timeout: 3))
        }
    }

    func testNoUpcomingOffersSavedUndatedTicket() throws {
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-empty", "-uitest-undated", "-AppleLanguages", "(en)"]
        app.launch()
        let action = app.buttons["walletNoUpcoming.action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "View all tickets")
        XCTAssertGreaterThanOrEqual(action.frame.height, 44)
        snap("tabs_no_upcoming_en")
        action.tap()
        XCTAssertTrue(app.buttons["segment.全部"].isSelected)
        XCTAssertTrue(app.staticTexts["UI test undated ticket"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Date TBD"].exists)
        snap("tabs_undated_en")
    }

    /// 全部 mode exposes the search field.
    func testSearchFieldVisible() throws {
        app.buttons["segment.全部"].tap()
        XCTAssertTrue(app.textFields["ticketSearchField"].waitForExistence(timeout: 2))
    }

    /// Archive flow: swipe the top pile card to mark used → archive entry → archive view.
    func testArchiveFlow() throws {
        let card = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        do {
            // SwiftUI may expose a single title text as the accessibility
            // element. Use that real vertical row, but swipe the entire card
            // width, not the title's narrow text bounds (threshold is 120pt).
            let y = card.frame.midY / app.frame.height
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y))
            let end   = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
            start.press(forDuration: 0.05, thenDragTo: end)
            sleep(1)
        }
        let archiveEntry = app.buttons["archiveEntry"].firstMatch
        XCTAssertTrue(archiveEntry.waitForExistence(timeout: 3))
        archiveEntry.tap()
        sleep(1)
        snap("archive_view")
    }

    /// Renewal flow: an expired ticket in the archive exposes "编辑有效期",
    /// which opens the renewal sheet. Relies on the -uitest-seed-expired hook
    /// in PassoApp to guarantee a deterministic expired ticket.
    func testRenewalFlowFromArchive() throws {
        // setUp already launched without the seed; relaunch with it.
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-seed-expired", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        // Enter the archive from the 票据 tab.
        let archiveEntry = app.buttons["archiveEntry"].firstMatch
        XCTAssertTrue(archiveEntry.waitForExistence(timeout: 3), "archive entry should be reachable")
        archiveEntry.tap()

        // The seeded expired ticket should be listed.
        let row = app.staticTexts["已过期电影票"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "expired ticket should appear in the archive")

        // Leading swipe reveals the renewal action (expired ⇒ canRenew, not canRestore).
        row.swipeRight()
        let renewAction = app.buttons["编辑有效期"].firstMatch
        XCTAssertTrue(renewAction.waitForExistence(timeout: 2), "renewal swipe action should be offered")
        renewAction.tap()

        // The renewal sheet appears with its date picker and confirm button.
        XCTAssertTrue(app.staticTexts["选择新的有效期"].waitForExistence(timeout: 2), "renewal sheet should open")
        snap("renewal_sheet")
        XCTAssertTrue(app.buttons["续期"].waitForExistence(timeout: 2), "renew confirm button should be present")
    }

    /// Detail page width must stay stable when the async map snapshot loads
    /// (regression: scaledToFill snapshot widened the info card / ate the margins).
    func testDetailMapWidth() throws {
        let card = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        card.tap()
        sleep(1)
        snap("detail_initial")    // map placeholder
        sleep(4)
        snap("detail_after_map")  // map loaded — width must be unchanged
        // The floating system tab bar previously overlapped the Wallet CTA.
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Detail screen must not crowd its Wallet action with a global tab bar.")
        let wallet = app.buttons["detailWalletAction"]
        if !wallet.isHittable { app.swipeUp() }
        XCTAssertTrue(wallet.isHittable, "Wallet action must be reachable without tapping the external service")
        snap("detail_wallet_action")
    }

    /// Detail expiry row should open a focused validity editor.
    func testDetailExpiryRowOpensEditor() throws {
        app.tabBars.buttons["卡包"].tap()

        let memberCard = app.staticTexts["星巴克金卡"].firstMatch
        XCTAssertTrue(memberCard.waitForExistence(timeout: 2))
        memberCard.tap()

        let expiryRow = app.buttons["detailExpiryRow"]
        XCTAssertTrue(expiryRow.waitForExistence(timeout: 2))
        expiryRow.tap()

        XCTAssertTrue(app.navigationBars["编辑过期时间"].waitForExistence(timeout: 2))

        let expiryToggle = app.switches["设置过期时间"]
        XCTAssertTrue(expiryToggle.waitForExistence(timeout: 2))
        XCTAssertEqual(expiryToggle.value as? String, "0")
        XCTAssertFalse(app.datePickers["过期时间"].exists)

        expiryToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let enabledPredicate = NSPredicate(format: "value == %@", "1")
        expectation(for: enabledPredicate, evaluatedWith: expiryToggle)
        waitForExpectations(timeout: 2)
        XCTAssertTrue(app.descendants(matching: .any)["expiryDatePicker"].waitForExistence(timeout: 2))
    }

    /// Edit-ticket sheet content should start near the top instead of being vertically centered.
    func testEditTicketSheetContentStartsNearTop() throws {
        let card = app.descendants(matching: .any).matching(identifier: "topTicketCard").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        card.tap()

        let moreButton = app.buttons["detailMoreMenu"]
        XCTAssertTrue(moreButton.waitForExistence(timeout: 2))
        moreButton.tap()

        let editTicket = app.buttons["编辑票据"]
        XCTAssertTrue(editTicket.waitForExistence(timeout: 2))
        editTicket.tap()

        let title = app.staticTexts["editTicketTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 2))
        sleep(1)
        snap("edit_ticket_top_spacing")
        XCTAssertGreaterThan(title.frame.minY, 70)
        XCTAssertLessThan(title.frame.minY, 130)

        let preview = app.descendants(matching: .any).matching(identifier: "editTicketPreview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 2))
        XCTAssertLessThan(preview.frame.minY - title.frame.maxY, 64)

        let typeLabel = app.staticTexts["票据类型"]
        XCTAssertTrue(typeLabel.waitForExistence(timeout: 2))

        let saveButton = app.buttons["保存"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 2))
        snap("edit_ticket_bottom_spacing")
        XCTAssertGreaterThan(app.frame.maxY - saveButton.frame.maxY, 16)
    }

    func testEditCancelDoesNotAutosaveAndExplicitSaveCommits() throws {
        let card = app.descendants(matching: .any)["topTicketCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        card.tap()
        func enterEditor() {
            app.buttons["detailMoreMenu"].tap()
            app.buttons["编辑票据"].tap()
            XCTAssertTrue(app.staticTexts["editTicketTitle"].waitForExistence(timeout: 4))
        }
        func titleField() -> XCUIElement {
            let field = app.textFields["活动名称"]
            for _ in 0..<3 {
                if field.isHittable { break }
                app.scrollViews.firstMatch.swipeUp()
            }
            XCTAssertTrue(field.isHittable)
            return field
        }
        enterEditor()
        let initial = titleField().value as? String ?? ""
        titleField().tap()
        titleField().typeText(" TEMP")
        XCTAssertNotEqual(titleField().value as? String, initial)
        app.buttons["recognitionBack"].tap()
        enterEditor()
        XCTAssertEqual(titleField().value as? String, initial)
        titleField().tap()
        titleField().typeText(" SAVED")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["detailMoreMenu"].waitForExistence(timeout: 4))
        enterEditor()
        XCTAssertEqual(titleField().value as? String, initial + " SAVED")
        snap("edit_commit")
    }

    func testUnsignedWalletFallbackSavesLocally() throws {
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-empty", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        app.buttons["importMenu"].tap()
        app.buttons["手动新建"].tap()
        XCTAssertTrue(app.buttons["添加到 Wallet"].waitForExistence(timeout: 4))
        let title = app.textFields["活动名称"]
        for _ in 0..<3 {
            if title.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(title.isHittable)
        title.tap()
        title.typeText("QA unsigned local ticket")
        app.buttons["添加到 Wallet"].tap()
        let alert = app.alerts["签名失败"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        snap("wallet_unconfigured_local_fallback")
        alert.buttons["仅保存到票夹"].tap()
        let confirmation = app.staticTexts["confirmInfoTitle"]
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirmation)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 8), .completed)
        app.buttons["segment.全部"].tap()
        XCTAssertTrue(app.staticTexts["QA unsigned local ticket"].firstMatch.waitForExistence(timeout: 5))
    }

    func testCardManualEditorUsesMemberFieldsAndOptionalDate() throws {
        app.terminate()
        app.launchArguments = ["-uitest", "-uitest-empty", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        app.tabBars.buttons["卡包"].tap()
        app.buttons["cardImportMenu"].tap()
        app.buttons["手动新建"].tap()
        XCTAssertTrue(app.staticTexts["confirmInfoTitle"].waitForExistence(timeout: 4))
        let dateToggle = app.switches["recognitionDateToggle"]
        for _ in 0..<4 {
            if dateToggle.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(dateToggle.isHittable)
        XCTAssertEqual(dateToggle.value as? String, "0")
        let member = app.textFields["会员等级"]
        for _ in 0..<4 {
            if member.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(member.isHittable)
        XCTAssertTrue(app.textFields["会员积分"].exists)
        member.tap()
        member.typeText("QA Gold")
        snap("member_editor")
        // This fixture is intentionally not persisted; the editor is cancelled.
        app.buttons["recognitionBack"].tap()
        XCTAssertTrue(app.buttons["cardImportMenu"].waitForExistence(timeout: 4))
    }

    /// Dedicated synthetic simulator only. The operating-system Photos app
    /// is the real share host (not the companion QA fixture).
    func testPhotosAppShareSyntheticTicket() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PASSO_PHOTOS_SHARE_QA"] == "1",
                          "Requires dedicated simulator with unique synthetic Photos share image")
        let launchArgs = ["-uitest", "-uitest-system-share", "-AppleLanguages", "(zh-Hans)"]
        app.terminate()
        app.launchArguments = launchArgs + ["-uitest-reset-system-share"]
        app.launch()
        app.terminate()

        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        let welcome = photos.buttons.matching(NSPredicate(format: "label == %@ OR label == %@ OR label == %@ OR label == %@", "Continue", "继续", "Get Started", "开始使用")).firstMatch
        for _ in 0..<3 {
            if welcome.waitForExistence(timeout: 3), welcome.isHittable {
                welcome.tap()
                sleep(1)
            } else { break }
        }
        // A clean Photos app asks about notifications after its welcome. Decline
        // only on the dedicated simulator: notifications are irrelevant to share.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "不允许", "Don't Allow")).firstMatch
        if deny.waitForExistence(timeout: 4) { deny.tap() }
        sleep(1)
        let back = photos.buttons["PUOneUpBarButtonItemIdentifierDone"]
        if back.exists && back.isHittable { back.tap() }
        snap("photos_library")
        print("Photos initial AX: \(photos.debugDescription)")
        let photosGrid = photos.images.matching(identifier: "PXGGridLayout-Info").allElementsBoundByIndex
        guard let latest = photosGrid.last, latest.exists, !latest.frame.isEmpty else {
            XCTFail("Photos grid has no accessible synthetic photo thumbnail")
            return
        }
        if latest.isHittable {
            latest.tap()
        } else {
            // iOS26 Photos renders grid cells as non-hittable Images. The
            // observed last thumbnail on the dedicated grid is the new white
            // synthetic ticket; tap its AX frame rather than a guessed point.
            let frame = latest.frame
            XCTAssertTrue(photos.frame.contains(frame))
            let origin = photos.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: frame.midX - photos.frame.minX, dy: frame.midY - photos.frame.minY)).tap()
        }
        let share = photos.buttons["PUOneUpBarButtonItemIdentifierShare"]
        if !share.waitForExistence(timeout: 3) { photos.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        snap("photos_selected_image")
        print("Photos selected AX: \(photos.debugDescription)")
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        snap("photos_share_sheet")
        let extensionButton = photos.buttons["Passo"].firstMatch
        if extensionButton.waitForExistence(timeout: 3), extensionButton.isHittable {
            extensionButton.tap()
        } else {
            // Actual captured Photos share sheet on dedicated iPhone17 Pro,
            // iOS 26.5: Passo is second in the row, center x=0.385/y=0.548.
            // The remote sheet does not expose its button in this OS runtime.
            XCTAssertEqual(photos.frame.width, 402, accuracy: 1)
            photos.coordinate(withNormalizedOffset: CGVector(dx: 0.385, dy: 0.548)).tap()
        }
        let done = photos.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "完成", "Done")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        snap("photos_share_extension_success")
        done.tap()

        app.launchArguments = launchArgs
        app.launch()
        let confirm = app.staticTexts["confirmInfoTitle"]
        let title = app.textFields["活动名称"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertTrue((title.value as? String ?? "").lowercased().contains("synthetic photos"), "Actual imported photo title: \(String(describing: title.value))")
        let barcode = app.textFields["条码内容"]
        for _ in 0..<4 {
            if barcode.exists { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertEqual(barcode.value as? String, "PAS-PHOTOS-SHARE-QA")
        let seat = app.textFields["座位"].firstMatch
        XCTAssertTrue(seat.exists)
        let seatValue = seat.value as? String ?? ""
        XCTAssertTrue(seatValue.isEmpty || seatValue == seat.placeholderValue, "No seat was printed, got: \(seatValue)")
        snap("photos_share_recognized_confirmation")
        app.terminate()
        app.launch()
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "Unconfirmed Photos share must survive cold launch")
        app.buttons["仅保存到票夹"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 8), .completed)
        app.terminate()
        app.launch()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "Saved Photos share must not reappear")
        app.buttons["segment.全部"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Synthetic Photos")).firstMatch.waitForExistence(timeout: 5))
        snap("photos_share_saved_ticket")
    }
}
