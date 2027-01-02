import XCTest
@testable import Passo

/// Verifies the pass.json shape required by PassKit (P0-3).
final class PassBuilderTests: XCTestCase {

    private func buildJSON(_ ticket: Ticket) throws -> [String: Any] {
        let data = try PassBuilder.buildPassJSON(
            snapshot: TicketSnapshot(ticket: ticket),
            teamIdentifier: "TEAMID",
            passTypeIdentifier: "pass.com.passo.ticket"
        )
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLegacyBarcodeIsSingleDictAndBarcodesIsArray() throws {
        let t = Ticket(ticketType: .movie, barcodeValue: "ABC123", barcodeFormat: "QR")
        let json = try buildJSON(t)

        // legacy `barcode` must be a single dict, not an array
        XCTAssertTrue(json["barcode"] is [String: Any])
        // modern `barcodes` must be an array
        XCTAssertTrue(json["barcodes"] is [[String: Any]])
    }

    func testUnsupportedBarcodeCannotSilentlyBecomeQR() throws {
        for format in ["DataMatrix", "EAN13", "Code39", "unknown"] {
            XCTAssertThrowsError(try buildJSON(Ticket(ticketType: .generic, barcodeValue: "ABC", barcodeFormat: format)))
            XCTAssertNil(WatchBarcodeRenderer.pngData(value: "ABC", format: format))
        }
        let json = try buildJSON(Ticket(ticketType: .generic, barcodeValue: "中文", barcodeFormat: "Aztec"))
        let code = try XCTUnwrap(json["barcode"] as? [String: Any])
        XCTAssertEqual(code["format"] as? String, "PKBarcodeFormatAztec")
        XCTAssertEqual(code["messageEncoding"] as? String, "utf-8")
        XCTAssertNotNil(WatchBarcodeRenderer.pngData(value: "ABC", format: "Aztec"))
    }

    func testEmptyBarcodeOmitsBarcodeKeys() throws {
        let t = Ticket(ticketType: .movie, barcodeValue: "")
        let json = try buildJSON(t)
        XCTAssertNil(json["barcode"])
        XCTAssertNil(json["barcodes"])
    }

    func testBoardingPassHasTransitType() throws {
        let t = Ticket(ticketType: .train, barcodeValue: "X")
        let json = try buildJSON(t)
        let boarding = try XCTUnwrap(json["boardingPass"] as? [String: Any])
        XCTAssertEqual(boarding["transitType"] as? String, "PKTransitTypeTrain")
    }

    func testNonBoardingPassHasNoTransitType() throws {
        let t = Ticket(ticketType: .movie, barcodeValue: "X")
        let json = try buildJSON(t)
        let event = try XCTUnwrap(json["eventTicket"] as? [String: Any])
        XCTAssertNil(event["transitType"])
    }

    func testColorsPresent() throws {
        let t = Ticket(ticketType: .member, barcodeValue: "X")
        let json = try buildJSON(t)
        XCTAssertEqual(json["foregroundColor"] as? String, "rgb(255, 255, 255)")
        XCTAssertNotNil(json["backgroundColor"] as? String)
        XCTAssertNotNil(json["labelColor"] as? String)
        // member → storeCard style
        XCTAssertNotNil(json["storeCard"])
    }

    func testMembershipExpiryWithoutEventDateAndExplicitNoExpiry() throws {
        let expiry = Date(timeIntervalSince1970: 1_900_000_000)
        let membership = Ticket(ticketType: .member, expiresAt: expiry)
        XCTAssertEqual(try buildJSON(membership)["expirationDate"] as? String, ISO8601DateFormatter().string(from: expiry))
        let noExpiry = Ticket(ticketType: .generic, eventDate: expiry)
        XCTAssertNil(try buildJSON(noExpiry)["expirationDate"])
    }

    func testSigningRejectsMissingConfigurationAndNonPassResponse() throws {
        XCTAssertThrowsError(try SigningService.validateConfiguration(team: "", passType: "pass.com.passo.ticket"))
        XCTAssertThrowsError(try SigningService.validateConfiguration(team: "$(DEVELOPMENT_TEAM)", passType: "pass.com.passo.ticket"))
        XCTAssertNoThrow(try SigningService.validateConfiguration(team: "FAKETEAM", passType: "pass.com.passo.ticket"))
        XCTAssertThrowsError(try SigningService.validatePassData(Data("<html>not a pass</html>".utf8), serial: "serial", passType: "pass.com.passo.ticket"))
    }
}
