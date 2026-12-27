import Foundation
import SwiftData
import XCTest
@testable import Passo

/// Snapshot of the pre-archive Ticket entity (parent of 971e0aa).
/// Keep the name and attribute types unchanged so this exercises a real on-disk
/// SwiftData schema upgrade, not two instances of today's in-memory schema.
private enum PreArchiveSchema {
    @Model
    final class Ticket {
        // Core identity
        var id: UUID
        var title: String
        var venue: String
        var ticketTypeRaw: String   // Persists TicketType.rawValue

        // Event timing
        var eventDate: Date?
        var eventTime: String       // "19:30" — display string from OCR
        var expiresAt: Date?

        // Seat / entry info
        var seatInfo: String        // e.g. "IMAX 4厅 · F排 7座"
        var extraField1Label: String
        var extraField1Value: String
        var extraField2Label: String
        var extraField2Value: String

        // Train-specific route (structurally different layout on card)
        var routeOrigin: String      // "北京南"
        var routeDestination: String // "上海虹桥"
        var routeDuration: String    // "4h 28m"
        var arrivalTime: String      // "13:10"

        // Member-specific
        var memberLevel: String      // "★ Gold"
        var memberPoints: String     // "2,560"

        // Scenic: timed admission window
        var admissionWindow: String  // "09:00 - 12:00"

        // Tags / badges (JSON array of strings, e.g. VIP通道, 含停车, 生日免费)
        var tagsJSON: String         // encoded as "["VIP通道","含停车"]"

        // Barcode
        var barcodeValue: String
        var barcodeFormat: String   // "QR", "Code128", "EAN13", etc.

        // Location for Wallet pass
        var latitude: Double?
        var longitude: Double?
        var venueAddress: String

        // Wallet integration
        var passSerialNumber: String?   // UUID assigned on Pass creation
        var isAddedToWallet: Bool

        // Metadata
        var notes: String
        var sourceApp: String           // "猫眼电影", "12306", "截图导入", etc.
        var importedAt: Date
        var isUsed: Bool
        var thumbnailData: Data?        // Cropped source image for card thumbnail

        // Reminder
        var reminderDate: Date?
        var reminderEnabled: Bool
        init(id: UUID, title: String) {
            self.id = id
            self.title = title
            venue = "Synthetic venue"
            ticketTypeRaw = "generic"
            eventTime = "10:00"
            seatInfo = "A1"
            extraField1Label = ""
            extraField1Value = ""
            extraField2Label = ""
            extraField2Value = ""
            routeOrigin = ""
            routeDestination = ""
            routeDuration = ""
            arrivalTime = ""
            memberLevel = ""
            memberPoints = ""
            admissionWindow = ""
            tagsJSON = "[]"
            barcodeValue = "fixture-migration"
            barcodeFormat = "QR"
            venueAddress = ""
            isAddedToWallet = false
            notes = "preserved on upgrade"
            sourceApp = "migration fixture"
            importedAt = Date(timeIntervalSince1970: 1_700_000_000)
            isUsed = true
            thumbnailData = Data([1, 2, 3])
            reminderEnabled = false
        }
    }
}

@MainActor
final class TicketMigrationTests: XCTestCase {
    func testPreArchiveStoreUpgradesWithoutLosingData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appendingPathComponent("fixture.store"), cloudKitDatabase: .none)
        let id = UUID()

        func writeLegacyStore() throws {
            let container = try ModelContainer(for: PreArchiveSchema.Ticket.self, configurations: config)
            let legacy = PreArchiveSchema.Ticket(id: id, title: "Legacy ticket")
            container.mainContext.insert(legacy)
            try container.mainContext.save()
        }
        try writeLegacyStore()

        let container = try ModelContainer(for: Ticket.self, configurations: config)
        let rows = try container.mainContext.fetch(FetchDescriptor<Ticket>())
        XCTAssertEqual(rows.count, 1)
        let ticket = try XCTUnwrap(rows.first)
        XCTAssertEqual(ticket.id, id)
        XCTAssertEqual(ticket.title, "Legacy ticket")
        XCTAssertEqual(ticket.venue, "Synthetic venue")
        XCTAssertEqual(ticket.barcodeValue, "fixture-migration")
        XCTAssertEqual(ticket.notes, "preserved on upgrade")
        XCTAssertEqual(ticket.thumbnailData, Data([1, 2, 3]))
        XCTAssertTrue(ticket.isUsed)
        XCTAssertFalse(ticket.isArchived)
        XCTAssertNil(ticket.archivedAt)
        XCTAssertTrue(ticket.isInArchive)
        ticket.isArchived = true
        ticket.archivedAt = Date(timeIntervalSince1970: 1_800_000_000)
        try container.mainContext.save()
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Ticket>()), 1)
    }

    func testSavedShareIDSurvivesStoreReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = directory.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let id = UUID()
        try JSONSerialization.data(withJSONObject: ["barcode": "fixture"])
            .write(to: queue.appendingPathComponent("1000-\(id.uuidString).json"))
        let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: directory))
        XCTAssertEqual(payload.ticketID, id)
        let config = ModelConfiguration(url: directory.appendingPathComponent("current.store"), cloudKitDatabase: .none)
        func saveBeforeQueueCleanup() throws {
            let container = try ModelContainer(for: Ticket.self, configurations: config)
            let ticket = Ticket(title: "Crash window fixture", barcodeValue: payload.barcodeValue)
            ticket.id = payload.ticketID
            container.mainContext.insert(ticket)
            try container.mainContext.save()
        }
        try saveBeforeQueueCleanup()
        let recovered = try XCTUnwrap(ShareImportService.nextPendingPayload(in: directory))
        let container = try ModelContainer(for: Ticket.self, configurations: config)
        let recoveredID = recovered.ticketID
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Ticket>(predicate: #Predicate { $0.id == recoveredID })), 1)
        XCTAssertTrue(ShareImportService.acknowledge(recovered))
        XCTAssertNil(ShareImportService.nextPendingPayload(in: directory))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Ticket>()), 1)
    }
}
