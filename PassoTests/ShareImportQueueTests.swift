import Foundation
import XCTest
@testable import Passo

final class ShareImportQueueTests: XCTestCase {
    func testTwoImportsStayIndependentAndSurviveReadUntilAcknowledged() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let queue = container.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let first = queue.appendingPathComponent("1000-first.json")
        let second = queue.appendingPathComponent("2000-second.json")
        let thumbnail = Data([1, 2, 3])
        try JSONSerialization.data(withJSONObject: ["barcode": "synthetic-one", "thumbnail": thumbnail.base64EncodedString()]).write(to: first)
        try JSONSerialization.data(withJSONObject: ["barcode": "synthetic-two"]).write(to: second)
        let firstPayload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(firstPayload.barcodeValue, "synthetic-one")
        XCTAssertEqual(firstPayload.thumbnailData, thumbnail)
        XCTAssertEqual(ShareImportService.nextPendingPayload(in: container)?.barcodeValue, "synthetic-one")
        XCTAssertEqual(ShareImportService.nextPendingPayload(in: container)?.ticketID, firstPayload.ticketID)
        XCTAssertTrue(ShareImportService.acknowledge(firstPayload))
        let secondPayload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(secondPayload.barcodeValue, "synthetic-two")
        XCTAssertNil(secondPayload.thumbnailData)
        XCTAssertNotEqual(secondPayload.ticketID, firstPayload.ticketID)
        XCTAssertTrue(ShareImportService.acknowledge(secondPayload))
        XCTAssertTrue(ShareImportService.acknowledge(secondPayload), "Cleanup after a previous successful acknowledgement is idempotent")
        XCTAssertNil(ShareImportService.nextPendingPayload(in: container))
    }

    func testLegacyPayloadStillLoadsAndDoesNotLeakThumbnailToNextItem() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["barcode": "legacy"]).write(to: container.appendingPathComponent("pending_import.json"))
        try Data([42]).write(to: container.appendingPathComponent("pending_thumb.jpg"))
        let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertNil(payload.thumbnailData, "Legacy thumbnail has no payload identity; never attach stale bytes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.appendingPathComponent("pending_thumb.jpg").path))
        XCTAssertTrue(ShareImportService.acknowledge(payload))
        XCTAssertNil(ShareImportService.nextPendingPayload(in: container))
        XCTAssertFalse(FileManager.default.fileExists(atPath: container.appendingPathComponent("pending_thumb.jpg").path))
    }

    func testImageOnlyImportIsRetainedForManualConfirmation() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let queue = container.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let thumbnail = Data([11, 22, 33])
        try JSONSerialization.data(withJSONObject: ["thumbnail": thumbnail.base64EncodedString()])
            .write(to: queue.appendingPathComponent("1000-image.json"))
        let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(payload.thumbnailData, thumbnail)
        XCTAssertTrue(payload.barcodeValue.isEmpty)
        XCTAssertTrue(payload.ocrText.isEmpty)
        XCTAssertTrue(ShareImportService.acknowledge(payload))
        XCTAssertNil(ShareImportService.nextPendingPayload(in: container))
    }

}
