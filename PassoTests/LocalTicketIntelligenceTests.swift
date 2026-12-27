import XCTest
import UIKit
import CoreImage
@testable import Passo

@MainActor
final class LocalTicketIntelligenceTests: XCTestCase {
    func testLiteralFieldsFillOnlyMissingValuesAndNeverChangeCriticalFields() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let ticket = Ticket(title: "Existing title", ticketType: .generic, eventDate: date,
                            eventTime: "19:45", barcodeValue: "ORIGINAL-QR", barcodeFormat: "QR")
        let evidence = LocalTicketEvidence(ocrText: "Concert\nExample Hall\nSeat A12", imageData: nil)
        let suggestion = TicketFieldSuggestion(title: "Invented title", venue: "Example Hall",
                                               seatInfo: "Seat A12", ticketTypeRaw: "concert", typeEvidence: "Concert")
        XCTAssertTrue(LocalTicketIntelligence.apply(suggestion, to: ticket, evidence: evidence))
        XCTAssertEqual(ticket.title, "Existing title")
        XCTAssertEqual(ticket.venue, "Example Hall")
        XCTAssertEqual(ticket.seatInfo, "Seat A12")
        XCTAssertEqual(ticket.ticketType, .concert)
        XCTAssertEqual(ticket.eventDate, date)
        XCTAssertEqual(ticket.eventTime, "19:45")
        XCTAssertEqual(ticket.barcodeValue, "ORIGINAL-QR")
        XCTAssertEqual(ticket.barcodeFormat, "QR")
    }

    func testContradictoryAndInventedSuggestionsAreRejected() {
        let ticket = Ticket(title: "Verified", venue: "Verified Hall", ticketType: .train,
                            seatInfo: "5A", barcodeValue: "QR1")
        let evidence = LocalTicketEvidence(ocrText: "Concert New Hall Seat B12", imageData: nil)
        let suggestion = TicketFieldSuggestion(title: "New Title", venue: "New Hall", seatInfo: "Seat B12",
                                               ticketTypeRaw: "concert", typeEvidence: "Concert")
        XCTAssertFalse(LocalTicketIntelligence.apply(suggestion, to: ticket, evidence: evidence))
        XCTAssertEqual(ticket.ticketType, .train)
        XCTAssertEqual(ticket.seatInfo, "5A")

        let blank = Ticket()
        let invented = TicketFieldSuggestion(title: "Missing title", venue: "Unknown venue",
                                             seatInfo: "Seat Z99", ticketTypeRaw: "train", typeEvidence: "Concert")
        XCTAssertFalse(LocalTicketIntelligence.apply(invented, to: blank, evidence: evidence))
        XCTAssertNil(blank.eventDate)
        XCTAssertTrue(blank.eventTime.isEmpty)
        XCTAssertTrue(blank.barcodeValue.isEmpty)
        XCTAssertEqual(blank.ticketType, .generic)
    }

    func testImageOnlyRequiresExplicitConsentAndHasRestrictedFields() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image {
            $0.cgContext.setFillColor(UIColor.white.cgColor)
            $0.cgContext.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let evidence = LocalTicketEvidence(ocrText: "", imageData: try XCTUnwrap(image.pngData()))
        let suggestion = TicketFieldSuggestion(title: "Visible title", venue: "Visible venue", seatInfo: "Invented seat",
                                               ticketTypeRaw: "member", typeEvidence: nil, usedImage: true)
        let ticket = Ticket()
        XCTAssertFalse(LocalTicketIntelligence.apply(suggestion, to: ticket, evidence: evidence))
        XCTAssertTrue(LocalTicketIntelligence.apply(suggestion, to: ticket, evidence: evidence,
                                                     allowImageOnlySuggestions: true))
        XCTAssertEqual(ticket.title, "Visible title")
        XCTAssertEqual(ticket.venue, "Visible venue")
        XCTAssertEqual(ticket.ticketType, .member)
        XCTAssertTrue(ticket.seatInfo.isEmpty)
        XCTAssertTrue(ticket.barcodeValue.isEmpty)
        XCTAssertNil(ticket.eventDate)
        XCTAssertNil(ticket.expiresAt)
    }

    func testDateMustMatchLiteralFullYearAndBeValidWithoutRollover() {
        let ticket = Ticket(eventTime: "19:45")
        let evidence = LocalTicketEvidence(ocrText: "Event 2028-02-29 at 19:45", imageData: nil)
        XCTAssertTrue(LocalTicketIntelligence.apply(TicketFieldSuggestion(eventDateText: "2028-02-29"),
                                                    to: ticket, evidence: evidence))
        let calendar = Calendar(identifier: .gregorian)
        let components = ticket.eventDate.map { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
        XCTAssertEqual(components?.year, 2028)
        XCTAssertEqual(components?.month, 2)
        XCTAssertEqual(components?.day, 29)
        XCTAssertEqual(components?.hour, 19)
        XCTAssertEqual(components?.minute, 45)
        XCTAssertEqual(ticket.eventTime, "19:45")

        for date in ["2027-02-29", "2028-02-30", "02-29", "2028-13-01", "2028-03-01"] {
            let blank = Ticket()
            let falseEvidence = LocalTicketEvidence(ocrText: date == "2028-03-01" ? "2028-02-29" : date, imageData: nil)
            XCTAssertFalse(LocalTicketIntelligence.apply(TicketFieldSuggestion(eventDateText: date),
                                                         to: blank, evidence: falseEvidence), date)
            XCTAssertNil(blank.eventDate, date)
        }
        // Never overwrite a deterministic date, even with matching model evidence.
        XCTAssertFalse(LocalTicketIntelligence.apply(TicketFieldSuggestion(eventDateText: "2028-03-01"),
            to: ticket, evidence: LocalTicketEvidence(ocrText: "2028-03-01", imageData: nil)))
    }

    func testBlankAndOversizedImageNeverTriggerGeneration() async {
        let blank = LocalTicketEvidence(ocrText: "  ", imageData: nil)
        XCTAssertFalse(LocalTicketIntelligence.canAnalyze(blank))
        let noSuggestion = await LocalTicketIntelligence.suggestion(for: blank)
        XCTAssertNil(noSuggestion)
        let oversized = LocalTicketEvidence(ocrText: "", imageData: Data(count: LocalTicketEvidence.maxImageBytes + 1))
        XCTAssertNil(oversized.decodedImage())
        XCTAssertFalse(LocalTicketIntelligence.canAnalyze(oversized))
        let bounded = LocalTicketEvidence(ocrText: String(repeating: "a", count: 5_000), imageData: nil)
        XCTAssertEqual(bounded.boundedText.count, LocalTicketEvidence.maxTextCharacters)
    }

    func testDeadlineAndCancellationReturnNilWithoutWaitingForWorker() async {
        let clock = ContinuousClock()
        let start = clock.now
        let result = await LocalTicketIntelligence.boundedResult(timeout: .milliseconds(10)) {
            try? await Task.sleep(for: .seconds(5))
            return TicketFieldSuggestion(title: "Late")
        }
        XCTAssertNil(result)
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(1))

        let cancelled = Task {
            await LocalTicketIntelligence.boundedResult(timeout: .seconds(5)) {
                try? await Task.sleep(for: .seconds(5))
                return TicketFieldSuggestion(title: "Late")
            }
        }
        cancelled.cancel()
        let cancelledResult = await cancelled.value
        XCTAssertNil(cancelledResult)
    }

    func testFastResultWinsDeadline() async {
        let expected = TicketFieldSuggestion(title: "Fast")
        let result = await LocalTicketIntelligence.boundedResult(timeout: .seconds(1)) { expected }
        XCTAssertEqual(result, expected)
    }

    func testCameraFrameRendererRotatesAndBoundsImageEvidence() throws {
        let frame = CIImage(color: CIColor(color: .blue))
            .cropped(to: CGRect(x: 0, y: 0, width: 2400, height: 1200))
        let data = try XCTUnwrap(CameraFrameRenderer().render(frame, orientation: .right))
        XCTAssertTrue(LocalRecognitionImage.isValid(data))
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(image.width, 800)
        XCTAssertEqual(image.height, 1600)
    }

    func testModelCannotReintroduceCrossLinePhantomSeat() {
        let ticket = Ticket(ticketType: .movie)
        let evidence = LocalTicketEvidence(ocrText: "Synthetic Photos ticket\nIMAX ticket\n2099-06-12 19:45", imageData: nil)
        let suggestion = TicketFieldSuggestion(seatInfo: "t 2099")
        XCTAssertFalse(LocalTicketIntelligence.apply(suggestion, to: ticket, evidence: evidence))
        XCTAssertTrue(ticket.seatInfo.isEmpty)
    }
}
