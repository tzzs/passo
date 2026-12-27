import Foundation
import CryptoKit

// MARK: - Share Import Service

enum ShareImportService {
    private static let appGroupID = "group.com.passo.app"

    struct Payload {
        let ticketID: UUID
        let barcodeValue: String
        let barcodeFormat: String
        let ocrText: String
        let thumbnailData: Data?
        fileprivate let sourceFiles: [URL]
    }

    /// Pending payloads survive cold launches, failed URL handoff and app termination.
    /// Reading does not delete a queued import before the confirmation sheet closes.
    static func nextPendingPayload() -> Payload? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-share-fixture") {
            return nextPendingPayload(in: URL.applicationSupportDirectory.appending(path: "Passo/UITestShareQueue"))
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest"),
           !ProcessInfo.processInfo.arguments.contains("-uitest-system-share") { return nil }
        #endif
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else { return nil }
        return nextPendingPayload(in: container)
    }

    static func nextPendingPayload(in container: URL) -> Payload? {
        // Compatibility with the old single-slot format.
        let legacy = container.appendingPathComponent("pending_import.json")
        let thumbnail = container.appendingPathComponent("pending_thumb.jpg")
        if let payload = decode(legacy, legacyThumbnail: thumbnail) { return payload }

        let queue = container.appendingPathComponent("pending_imports", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)) ?? []
        for file in files.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let payload = decode(file) { return payload }
        }
        return nil
    }

    private static func decode(_ url: URL, legacyThumbnail: URL? = nil) -> Payload? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return nil }
        let barcodeValue = json["barcode"] ?? ""
        let ocrText = json["ocr"] ?? ""
        // The old fixed thumbnail path has no identity. A later URL-only
        // share could overwrite JSON but leave the earlier image. We cannot
        // safely associate it, so keep its bytes until acknowledgment and
        // only attach a thumbnail stored inside this atomic payload.
        let thumbnail = json["thumbnail"].flatMap { Data(base64Encoded: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        guard !barcodeValue.isEmpty || ocrText.count > 10 || thumbnail != nil else { return nil }
        return Payload(ticketID: stableTicketID(url: url, data: data), barcodeValue: barcodeValue, barcodeFormat: json["format"] ?? "QR",
                       ocrText: ocrText, thumbnailData: thumbnail, sourceFiles: [url] + [legacyThumbnail].compactMap { $0 })
    }

    /// The file's UUID is generated once by the extension. Reuse it as the
    /// ticket's ID so a crash *after* SwiftData save but before queue cleanup
    /// cannot create a duplicate. Legacy single-slot payloads have no UUID:
    /// derive one from the snapshot, including its creation time.
    private static func stableTicketID(url: URL, data: Data) -> UUID {
        let stem = url.deletingPathExtension().lastPathComponent
        if let suffix = UUID(uuidString: String(stem.suffix(36))) { return suffix }
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate?.timeIntervalSince1970 ?? 0
        let digest = SHA256.hash(data: Data("\(stem):\(created):".utf8) + data)
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    @discardableResult
    static func acknowledge(_ payload: Payload) -> Bool {
        // An absent file is already consumed; any other I/O error must stop the
        // automatic drain rather than repeatedly presenting the same item.
        for url in payload.sourceFiles {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { continue }
            catch { return false }
        }
        return true
    }
}

extension Notification.Name {
    static let passoShareImport = Notification.Name("com.passo.shareImport")
}
