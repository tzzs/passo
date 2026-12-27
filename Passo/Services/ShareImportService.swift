import Foundation

// MARK: - Share Import Service

enum ShareImportService {
    private static let appGroupID = "group.com.passo.app"

    struct Payload {
        let barcodeValue: String
        let barcodeFormat: String
        let ocrText: String
        let thumbnailData: Data?
        fileprivate let sourceFiles: [URL]
    }

    /// Pending payloads survive cold launches, failed URL handoff and app termination.
    /// Reading does not delete a queued import before the confirmation sheet closes.
    static func nextPendingPayload() -> Payload? {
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
        guard !barcodeValue.isEmpty || ocrText.count > 10 else { return nil }
        let thumbnail = legacyThumbnail.flatMap { try? Data(contentsOf: $0) }
            ?? json["thumbnail"].flatMap { Data(base64Encoded: $0) }
        return Payload(barcodeValue: barcodeValue, barcodeFormat: json["format"] ?? "QR",
                       ocrText: ocrText, thumbnailData: thumbnail, sourceFiles: [url] + [legacyThumbnail].compactMap { $0 })
    }

    static func acknowledge(_ payload: Payload) {
        // Acknowledgement is explicit on sheet dismissal; another queued item
        // has a different file path and is not affected.
        for url in payload.sourceFiles { try? FileManager.default.removeItem(at: url) }
    }
}

extension Notification.Name {
    static let passoShareImport = Notification.Name("com.passo.shareImport")
}
