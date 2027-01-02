import Foundation
import XCTest
@testable import Passo

@MainActor
final class AchievementServiceTests: XCTestCase {
    func testPersistedLedgerRecoversBackfillWithoutBannerAndKeepsLiveProgress() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("events.json")
        let ticket = Ticket(ticketType: .movie)
        let service = AchievementService(fileURL: file, inMemory: false)
        service.recover(tickets: [ticket])
        XCTAssertNil(service.banner)
        service.record([.walletAdded], ticket: ticket)
        XCTAssertEqual(service.banner?.achievementIDs, ["first-wallet"])
        let reloaded = AchievementService(fileURL: file, inMemory: false)
        XCTAssertEqual(reloaded.ledger.score, 30)
        reloaded.recover(tickets: [ticket])
        reloaded.record([.walletAdded], ticket: ticket)
        XCTAssertNil(reloaded.banner)
        XCTAssertEqual(reloaded.ledger.events.count, 2)
    }

    func testUnreadableLedgerIsPreserved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let corrupt = Data([1, 2, 3])
        try corrupt.write(to: file)
        let service = AchievementService(fileURL: file, inMemory: false)
        XCTAssertTrue(service.storageUnavailable)
        service.record([.ticketImported], ticket: Ticket())
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        XCTAssertNil(service.banner)
    }
}
