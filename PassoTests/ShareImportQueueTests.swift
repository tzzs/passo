import Foundation
import UIKit
import ImageIO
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
        XCTAssertNil(secondPayload.recognitionImageData)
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
        XCTAssertNil(payload.recognitionImageData)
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

    func testRecognitionImageIsBoundedAndOrientationNormalized() throws {
        let source = fixtureImage(color: .systemBlue, size: CGSize(width: 1900, height: 630))
        let cgImage = try XCTUnwrap(source.cgImage)
        let rotated = UIImage(cgImage: cgImage, scale: 1, orientation: .right)
        let jpeg = try XCTUnwrap(LocalRecognitionImage.makeData(from: rotated))
        XCTAssertTrue(LocalRecognitionImage.isValid(jpeg))
        XCTAssertLessThanOrEqual(jpeg.count, LocalRecognitionImage.maxBytes)
        let decoded = try XCTUnwrap(UIImage(data: jpeg))
        let output = try XCTUnwrap(decoded.cgImage)
        XCTAssertEqual(decoded.imageOrientation, .up)
        XCTAssertLessThanOrEqual(max(output.width, output.height), LocalRecognitionImage.maxPixelDimension)
        XCTAssertGreaterThan(output.height, output.width)
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        // New JPEGs can have encoder-generated dimension/orientation metadata;
        // they must not carry original capture/location/comment metadata.
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
    }

    func testRecognitionImagesRemainAssociatedAndArePurgedWithEachPayload() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let queue = container.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let red = try XCTUnwrap(LocalRecognitionImage.makeData(from: fixtureImage(color: .red)))
        let blue = try XCTUnwrap(LocalRecognitionImage.makeData(from: fixtureImage(color: .blue)))
        XCTAssertNotEqual(red, blue)
        let first = queue.appendingPathComponent("1000-\(UUID().uuidString).json")
        let second = queue.appendingPathComponent("2000-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: ["barcode": "one", "recognitionImage": red.base64EncodedString()]).write(to: first)
        try JSONSerialization.data(withJSONObject: ["barcode": "two", "recognitionImage": blue.base64EncodedString()]).write(to: second)
        let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(payload.recognitionImageData, red)
        XCTAssertEqual(ShareImportService.nextPendingPayload(in: container)?.recognitionImageData, red)
        XCTAssertTrue(ShareImportService.acknowledge(payload))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        let next = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(next.recognitionImageData, blue)
        XCTAssertTrue(ShareImportService.acknowledge(next))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertNil(ShareImportService.nextPendingPayload(in: container))
    }

    func testInvalidRecognitionImageDoesNotDiscardUsableEvidence() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let queue = container.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let oversized = Data(repeating: 0, count: LocalRecognitionImage.maxBytes + 1)
        let giantJPEG = try XCTUnwrap(fixtureImage(color: .red, size: CGSize(width: 1601, height: 10)).jpegData(compressionQuality: 0.75))
        XCTAssertFalse(LocalRecognitionImage.isValid(giantJPEG))
        for (index, invalid) in ["not-base64!", Data([1, 2, 3]).base64EncodedString(), oversized.base64EncodedString(), giantJPEG.base64EncodedString()].enumerated() {
            let file = queue.appendingPathComponent("fixture-\(index).json")
            try JSONSerialization.data(withJSONObject: ["barcode": "retain-me", "recognitionImage": invalid]).write(to: file)
            let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
            XCTAssertEqual(payload.barcodeValue, "retain-me")
            XCTAssertNil(payload.recognitionImageData)
            XCTAssertTrue(ShareImportService.acknowledge(payload))
        }
    }

    func testOversizedQueueRecordDoesNotBlockLaterValidImport() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: container) }
        let queue = container.appendingPathComponent("pending_imports")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        let oversized = queue.appendingPathComponent("1000-oversized.json")
        try Data(repeating: 32, count: ShareQueueBounds.maxPayloadBytes + 1).write(to: oversized)
        try JSONSerialization.data(withJSONObject: ["barcode": "next-valid"]).write(to: queue.appendingPathComponent("2000-valid.json"))
        let payload = try XCTUnwrap(ShareImportService.nextPendingPayload(in: container))
        XCTAssertEqual(payload.barcodeValue, "next-valid")
        XCTAssertTrue(ShareImportService.acknowledge(payload))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oversized.path), "Never acknowledge data that was not imported")
    }

    private func fixtureImage(color: UIColor, size: CGSize = CGSize(width: 64, height: 32)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

}
