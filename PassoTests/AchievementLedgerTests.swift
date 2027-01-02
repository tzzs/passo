import Foundation

import XCTest
@testable import Passo

final class AchievementLedgerTests: XCTestCase {
    private func event(_ kind: AchievementEvent.Kind, id: UUID = UUID(), type: String = "movie", time: TimeInterval = 1_700_000_000, source: AchievementEvent.Source = .live) -> AchievementEvent {
        .init(kind: kind, ticketID: id, ticketTypeRaw: type, createdAt: Date(timeIntervalSince1970: time), source: source)
    }

    func testBackfillIsIdempotentAndSuppressesAnnouncements() throws {
        var ledger = AchievementLedger()
        let first = event(.ticketImported, source: .backfill)
        ledger.recover([first, first])
        ledger.recover([first])
        XCTAssertEqual(ledger.events.count, 1)
        XCTAssertEqual(ledger.score, 20)
        XCTAssertEqual(ledger.announced, ["first-import", "first-movie"])
        XCTAssertTrue(ledger.record([event(.ticketImported, id: first.ticketID)]).isEmpty)
        let restored = try JSONDecoder().decode(AchievementLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(restored.score, 20)
        XCTAssertEqual(restored.announced, ledger.announced)
    }

    func testAllEighteenRulesLevelsAndHistorySurviveDeletion() throws {
        var ledger = AchievementLedger()
        let types = ["movie", "concert", "train", "scenic", "generic", "member"]
        var actions: [AchievementEvent] = []
        for i in 0..<50 {
            let imported = event(.ticketImported, type: i < 10 ? "member" : types[i % types.count], time: i == 0 ? 1_700_000_000 : 1_710_000_000)
            actions.append(imported)
            if i < 10 { actions.append(event(.cardCreated, id: imported.ticketID, type: "member")) }
            if i < 5 { actions.append(event(.ticketArchived, id: imported.ticketID)) }
            if i == 0 {
                actions.append(event(.walletAdded, id: imported.ticketID))
                actions.append(event(.reminderSet, id: imported.ticketID))
                actions.append(event(.ticketUsed, id: imported.ticketID))
            }
        }
        XCTAssertEqual(ledger.level.number, 1)
        XCTAssertEqual(Set(ledger.record(actions)).count, 18)
        XCTAssertEqual(ledger.progress.filter(\.unlocked).count, 18)
        XCTAssertEqual(ledger.score, 350)
        XCTAssertEqual(ledger.level.number, 5)
        ledger.recover([]) // all original tickets deleted
        XCTAssertEqual(ledger.score, 350)
        XCTAssertTrue(ledger.record(actions).isEmpty)
        XCTAssertEqual(ledger.events.count, actions.count)
    }

    func testDistinctTypesAndMonthsDoNotCountDuplicateEvents() {
        var ledger = AchievementLedger()
        let first = event(.ticketImported)
        let duplicate = event(.ticketImported, id: first.ticketID, type: "train", time: 1_710_000_000)
        XCTAssertEqual(Set(ledger.record([first, duplicate])), ["first-import", "first-movie"])
        XCTAssertEqual(ledger.progress.first { $0.id == "types-3" }?.count, 1)
        XCTAssertEqual(ledger.progress.first { $0.id == "months-2" }?.count, 1)
        let more = ledger.record([event(.ticketImported, type: "concert", time: 1_710_000_000), event(.ticketImported, type: "train")])
        XCTAssertEqual(Set(more), ["first-concert", "first-train", "types-3", "months-2"])
        XCTAssertEqual(ledger.level.number, 3)
    }
}
