import UIKit
import Social
import ImageIO
import CoreImage
import Vision
import UniformTypeIdentifiers

// MARK: - Share Extension Entry Point

/// Receives images shared from other apps, runs barcode + OCR detection,
/// then hands the result off to the main Passo app via a shared App Group URL.
final class ShareViewController: UIViewController {

    private let appGroupID = "group.com.passo.app"
    private var didStart = false

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.systemBackground
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        extractAndProcess()
    }

    // MARK: - Extraction

    private func extractAndProcess() {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let providers = item.attachments else {
            cancel(message: "未收到任何内容")
            return
        }

        // Prefer image; fall back to URL
        if let imageProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            imageProvider.loadItem(forTypeIdentifier: UTType.image.identifier) { [weak self] data, error in
                guard error == nil else {
                    Task { @MainActor in
                        self?.cancel(message: "无法读取图片")
                    }
                    return
                }
                var image: UIImage?
                if let url  = data as? URL     { image = UIImage(contentsOfFile: url.path) }
                if let uiImg = data as? UIImage { image = uiImg }
                if let imgData = data as? Data  { image = UIImage(data: imgData) }

                guard let image else {
                    Task { @MainActor in
                        self?.cancel(message: "图片格式不支持")
                    }
                    return
                }
                Task { @MainActor in
                    await self?.analyze(image: image)
                }
            }
        } else if let urlProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            urlProvider.loadItem(forTypeIdentifier: UTType.url.identifier) { [weak self] data, _ in
                let urlString = (data as? URL)?.absoluteString ?? (data as? String ?? "")
                Task { @MainActor in
                    self?.handOff(barcodeValue: urlString, barcodeFormat: "QR", ocrText: "")
                }
            }
        } else {
            cancel(message: "Passo 暂不支持此类型内容")
        }
    }

    // MARK: - Analysis

    private func analyze(image: UIImage) async {
        guard let cgImage = image.cgImage else {
            cancel(message: "图片处理失败")
            return
        }

        let orientation = cgImagePropertyOrientation(from: image.imageOrientation)
        let barcodeReq = VNDetectBarcodesRequest()
        barcodeReq.symbologies = [.qr, .dataMatrix, .aztec, .code128, .ean13, .ean8, .itf14, .code39]

        let ocrReq = VNRecognizeTextRequest()
        ocrReq.recognitionLevel = .accurate
        ocrReq.recognitionLanguages = ["zh-Hans", "en-US"]
        ocrReq.usesLanguageCorrection = true

        // Vision capabilities can fail independently (especially in a share
        // extension/simulator). Do not discard the image or a successful
        // barcode because OCR alone failed.
        let barcodeHandler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        try? barcodeHandler.perform([barcodeReq])
        let ocrHandler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        try? ocrHandler.perform([ocrReq])

        let detected = barcodeReq.results?.first
        let fallbackQR = detected?.payloadStringValue == nil
            ? CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(),
                         options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?
                .features(in: CIImage(cgImage: cgImage),
                           options: [CIDetectorImageOrientation: NSNumber(value: orientation.rawValue)])
                .compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
            : nil
        let barcodeValue = detected?.payloadStringValue ?? fallbackQR ?? ""
        let barcodeFormat = barcodeFormatString(for: detected?.symbology)
        let ocrText = (ocrReq.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")

        // Keep image and recognition data in a single atomic queue item.
        let thumbData = image.preparingThumbnail(of: CGSize(width: 400, height: 400))?.jpegData(compressionQuality: 0.75)
        let recognitionImage = LocalRecognitionImage.makeData(from: image)
        handOff(barcodeValue: barcodeValue, barcodeFormat: barcodeFormat, ocrText: ocrText,
                thumbnailData: thumbData, recognitionImageData: recognitionImage)
    }

    // MARK: - Hand-Off

    private func handOff(barcodeValue: String, barcodeFormat: String, ocrText: String,
                         thumbnailData: Data? = nil, recognitionImageData: Data? = nil) {
        let thumbnail = thumbnailData.flatMap { !$0.isEmpty && $0.count <= ShareQueueBounds.maxThumbnailBytes ? $0 : nil }
        let recognitionImage = recognitionImageData.flatMap { LocalRecognitionImage.isValid($0) ? $0 : nil }
        guard !barcodeValue.isEmpty || ocrText.count > 10 || thumbnail != nil || recognitionImage != nil else {
            cancel(message: "未识别到票据信息")
            return
        }

        // Persist payload in App Group so Passo app can read on launch.
        // Surface failures instead of silently opening the app with no data —
        // a nil container almost always means the App Group is misconfigured.
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            cancel(message: "无法访问共享存储，请确认已开启 App Group（\(appGroupID)）")
            return
        }

        var payload: [String: String] = ["barcode": barcodeValue, "format": barcodeFormat, "ocr": ocrText]
        if let thumbnail { payload["thumbnail"] = thumbnail.base64EncodedString() }
        // Keep transient inference data in the same atomic record, tied to one
        // import UUID. Acknowledging save/discard removes the entire image too.
        if let recognitionImage {
            payload["recognitionImage"] = recognitionImage.base64EncodedString()
        }
        let queue = container.appendingPathComponent("pending_imports", isDirectory: true)
        let payloadURL = queue.appendingPathComponent("\(Int64(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).json")
        do {
            try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
            var data = try JSONSerialization.data(withJSONObject: payload)
            if data.count > ShareQueueBounds.maxPayloadBytes,
               !barcodeValue.isEmpty || ocrText.count > 10 || thumbnail != nil {
                // Retain the existing recognition evidence if the optional image
                // would make this record too large for the bounded queue reader.
                payload.removeValue(forKey: "recognitionImage")
                data = try JSONSerialization.data(withJSONObject: payload)
            }
            guard data.count <= ShareQueueBounds.maxPayloadBytes else {
                cancel(message: "导入数据过大，请缩小图片后重试。")
                return
            }
            try data.write(to: payloadURL, options: .atomic)
        } catch {
            cancel(message: "保存导入数据失败：\(error.localizedDescription)")
            return
        }

        // The iOS Share extension point does not promise to foreground the
        // containing app. Show truthful success after the durable write and ask
        // the user to return manually; no unsupported URL-opening attempt.
        let alert = UIAlertController(
            title: String(localized: "已保存待导入票据"),
            message: String(localized: "请打开 Passo 查看并确认票据信息。"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "完成"), style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
        })
        present(alert, animated: true)
    }

    private func cancel(message: String) {
        DispatchQueue.main.async { [weak self] in
            let alert = UIAlertController(title: "无法导入", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
                self?.extensionContext?.cancelRequest(withError: NSError(
                    domain: "com.passo.share",
                    code: 0,
                    userInfo: [NSLocalizedDescriptionKey: message]
                ))
            })
            self?.present(alert, animated: true)
        }
    }

    private func barcodeFormatString(for symbology: VNBarcodeSymbology?) -> String {
        guard let symbology else { return "QR" }
        switch symbology {
        case .qr:         return "QR"
        case .code128:    return "Code128"
        case .ean13:      return "EAN13"
        case .ean8:       return "EAN8"
        case .dataMatrix: return "DataMatrix"
        case .aztec:      return "Aztec"
        case .itf14:      return "ITF14"
        case .code39:     return "Code39"
        default:          return "QR"
        }
    }

    private func cgImagePropertyOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up:            return .up
        case .upMirrored:    return .upMirrored
        case .down:          return .down
        case .downMirrored:  return .downMirrored
        case .left:          return .left
        case .leftMirrored:  return .leftMirrored
        case .right:         return .right
        case .rightMirrored: return .rightMirrored
        @unknown default:    return .up
        }
    }
}
