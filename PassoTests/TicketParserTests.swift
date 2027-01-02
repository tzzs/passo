import XCTest
import UIKit
@testable import Passo

/// TicketParser classification + field extraction (P1-1).
final class TicketParserTests: XCTestCase {
    func testGeneratedQRCodePreservesPayloadInImageAnalysis() throws {
        let data = try XCTUnwrap(WatchBarcodeRenderer.pngData(value: "PASSO-QR-QA-123", format: "QR"))
        let image = try XCTUnwrap(UIImage(data: data))
        let result = try TicketParser.analyzeImage(image)
        XCTAssertEqual(result.barcodeValue, "PASSO-QR-QA-123")
        XCTAssertEqual(result.barcodeFormat, "QR")
    }

    func testUnrecognizedImportFromCardWalletDoesNotExpireInSevenDays() {
        let card = TicketParser.parse(barcodeValue: "synthetic-123", ocrText: "", preferredType: .member)
        XCTAssertEqual(card.ticketType, .member)
        XCTAssertNil(card.expiresAt)
        let ticket = TicketParser.parse(barcodeValue: "synthetic-123", ocrText: "")
        XCTAssertEqual(ticket.ticketType, .generic)
        XCTAssertNotNil(ticket.expiresAt)
    }


    func testClassifyByKeyword() {
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "IMAX 影厅 场次").ticketType, .movie)
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "G123 高铁 检票口").ticketType, .train)
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "会员 金卡 积分").ticketType, .member)
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "演唱会 大麦").ticketType, .concert)
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "故宫 博物院 游览").ticketType, .scenic)
        XCTAssertEqual(TicketParser.parse(barcodeValue: "", ocrText: "随便一些文字").ticketType, .generic)
    }

    /// Title extraction relies on per-line splitting — newline-joined OCR must work.
    func testTitleFromFirstMeaningfulLine() {
        let ocr = "订单号 20231101123456\n复仇者联盟\nIMAX 4 厅"
        let ticket = TicketParser.parse(barcodeValue: "", ocrText: ocr)
        XCTAssertEqual(ticket.title, "复仇者联盟")   // skips the order-number line
    }

    func testParseFillsDefaultExpiry() {
        // movie with an event date → expiresAt defaults to +1h, never nil.
        let ocr = "电影 影厅\n2030-06-01 19:30"
        let ticket = TicketParser.parse(barcodeValue: "X", ocrText: ocr)
        XCTAssertNotNil(ticket.expiresAt)
    }

    func testOCRDateUsesRecognizedTimeRatherThanMidnight() {
        let ticket = TicketParser.parse(barcodeValue: "SYNTHETIC-MOVIE", ocrText: "电影票\n2099-06-12 19:45\n测试影厅")
        let calendar = Calendar.current
        XCTAssertEqual(ticket.eventDate.map { calendar.component(.hour, from: $0) }, 19)
        XCTAssertEqual(ticket.eventDate.map { calendar.component(.minute, from: $0) }, 45)
    }

    func testRealOnDeviceVisionRecognizesSyntheticTicketImage() throws {
        let qrData = try XCTUnwrap(WatchBarcodeRenderer.pngData(value: "PASSO-LOCAL-OCR-QA", format: "QR"))
        let qr = try XCTUnwrap(UIImage(data: qrData))
        let config = UIGraphicsImageRendererFormat()
        config.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 760), format: config).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 760))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 52), .foregroundColor: UIColor.black]
            for (index, line) in ["Synthetic Cinema", "IMAX ticket", "2099-06-12 19:45"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: 50, y: 55 + 95 * index), withAttributes: attrs)
            }
            qr.draw(in: CGRect(x: 65, y: 360, width: 330, height: 330))
        }
        let result = try TicketParser.analyzeImage(image)
        XCTAssertEqual(result.barcodeValue, "PASSO-LOCAL-OCR-QA")
        XCTAssertTrue(result.ocrText.contains("IMAX"), result.ocrText)
        XCTAssertTrue(result.ocrText.contains("19:45"), result.ocrText)
        let ticket = TicketParser.parse(barcodeValue: result.barcodeValue, ocrText: result.ocrText)
        XCTAssertEqual(ticket.ticketType, .movie)
        XCTAssertEqual(ticket.eventTime, "19:45")
        XCTAssertEqual(ticket.eventDate.map { Calendar.current.component(.hour, from: $0) }, 19)
        XCTAssertTrue(ticket.seatInfo.isEmpty, "Image does not contain a seat")
        XCTAssertTrue(ticket.extraField2Value.isEmpty)
    }

    func testStockPhotosFixtureDoesNotInventSeatFromTicketAndDate() {
        let ticket = TicketParser.parse(
            barcodeValue: "PAS-PHOTOS-SHARE-QA",
            ocrText: "Synthetic Photos ticket\nIMAX ticket\n2099-06-12 19:45"
        )
        XCTAssertEqual(ticket.title, "Synthetic Photos ticket")
        XCTAssertEqual(ticket.ticketType, .movie)
        XCTAssertEqual(ticket.barcodeValue, "PAS-PHOTOS-SHARE-QA")
        XCTAssertEqual(ticket.eventTime, "19:45")
        XCTAssertEqual(ticket.eventDate.map { Calendar.current.component(.year, from: $0) }, 2099)
        XCTAssertEqual(ticket.eventDate.map { Calendar.current.component(.hour, from: $0) }, 19)
        XCTAssertTrue(ticket.seatInfo.isEmpty)
        XCTAssertTrue(ticket.extraField2Value.isEmpty)
    }

    func testExplicitChineseEnglishAndStandaloneSeatFormats() {
        let examples: [(TicketType, String, String)] = [
            (.movie, "电影票\nIMAX 4\nF排7座", "F排7座"),
            (.movie, "电影票\n座位：A12", "A12"),
            (.movie, "IMAX ticket\nSeat B 14", "B 14"),
            (.movie, "IMAX ticket\nRow F Seat 7", "Row F Seat 7"),
            (.movie, "IMAX ticket\nA12", "A12"),
            (.concert, "演唱会\n12排 18号", "12排 18号"),
            (.concert, "Concert ticket\nSeat 21", "21")
        ]
        for (type, text, expected) in examples {
            let ticket = TicketParser.parse(barcodeValue: "", ocrText: text)
            XCTAssertEqual(ticket.ticketType, type)
            XCTAssertEqual(ticket.seatInfo, expected, text)
            XCTAssertEqual(ticket.extraField2Value, expected, text)
        }
    }

    func testDatesHallNumbersTrainCodesAndEmbeddedWordsAreNotSeats() {
        for text in ["IMAX 4\n2027-01-06", "Cinema ticket 2099-06-12 IMAX", "IMAX ticket\nOrder ABC1234", "IMAX\nT\n2099", "IMAX ticket\nSeat 2099-06-12"] {
            let ticket = TicketParser.parse(barcodeValue: "", ocrText: text)
            XCTAssertTrue(ticket.seatInfo.isEmpty, text)
            XCTAssertTrue(ticket.extraField2Value.isEmpty, text)
        }
        let train = TicketParser.parse(barcodeValue: "", ocrText: "高铁 G1234\n2027-06-12\n订单 12345A9")
        XCTAssertTrue(train.seatInfo.isEmpty)
        XCTAssertTrue(train.extraField2Value.isEmpty)
        let assigned = TicketParser.parse(barcodeValue: "", ocrText: "G1234 高铁\n08车\n座位：18A")
        XCTAssertEqual(assigned.seatInfo, "08车 · 18A")
        XCTAssertEqual(assigned.extraField1Value, "08")
        XCTAssertEqual(assigned.extraField2Value, "18A")
        XCTAssertEqual(TicketParser.recognizedSeat(from: "高铁\n18A座", type: .train), "18A")
    }
}
