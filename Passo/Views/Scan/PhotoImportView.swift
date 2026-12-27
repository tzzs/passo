import SwiftUI
import PhotosUI
import Vision
import SwiftData

// MARK: - Photo Import View

/// Pick an image from the photo library, detect barcodes + OCR, then confirm.
struct PhotoImportView: View {
    @Environment(\.dismiss)      private var dismiss
    @ObservedObject private var achievements = AchievementService.shared
    @Environment(\.modelContext) private var modelContext

    /// When imported from the card wallet, an unrecognized result defaults here
    /// (.member) instead of .generic. nil = imported from the ticket flow.
    var preferredType: TicketType? = nil

    @AppStorage("isPro") private var isPro = false
    @Query private var allTickets: [Ticket]

    @State private var selectedItem: PhotosPickerItem?
    @State private var phase: Phase = .picking
    @State private var detectedTicket: Ticket?
    @State private var showProGate = false
    @State private var needsManualInput = false
    @State private var importEvidence: LocalTicketEvidence?

    private enum Phase {
        case picking
        case analyzing
        case failed(String)
        case confirmed
    }

    var body: some View {
        // The PhotosPicker is itself a system modal. Presenting a nested
        // confirmation sheet while the picker is dismissing can leave an
        // empty host on iOS 26. Show confirmation in the same parent sheet
        // instead; its existing dismiss action returns directly to the wallet.
        if let detectedTicket {
            RecognitionConfirmView(ticket: detectedTicket, importEvidence: importEvidence, shareNeedsManualInput: needsManualInput)
        } else {
            NavigationStack {
                Group {
                    switch phase {
                    case .picking:
                        pickerBody
                    case .analyzing, .confirmed:
                        analyzingOverlay
                    case .failed(let msg):
                        failedView(message: msg)
                    }
                }
                .navigationTitle("从相册导入")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
                .sheet(isPresented: $showProGate) {
                    ProUpgradeSheet()
                        .environmentObject(StoreService.shared)
                }
            }
        }
    }

    // MARK: Picker Body

    private var pickerBody: some View {
        VStack(spacing: 32) {
            Spacer()

            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 72, weight: .ultraLight))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                Text("选择票据截图")
                    .font(.system(size: 20, weight: .semibold))
                Text("支持电影票、火车票、演出票等各类截图")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            PhotosPicker(
                selection: $selectedItem,
                matching: .images,
                photoLibrary: .shared()
            ) {
                Label("打开相册", systemImage: "photo.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(height: 52)
                    .frame(maxWidth: 220)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.horizontal, AppSpacing.xl)
        .onChange(of: selectedItem) { _, item in
            guard let item else { return }
            Task { await analyze(item: item) }
        }
    }

    // MARK: Analyzing Overlay

    private var analyzingOverlay: some View {
        VStack(spacing: 20) {
            Spacer()
            ProgressView()
                .scaleEffect(1.4)
            Text("正在识别票据信息…")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    // MARK: Failed View

    private func failedView(message: String) -> some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.orange)

            VStack(spacing: 8) {
                Text("识别失败")
                    .font(.system(size: 18, weight: .semibold))
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("重新选择图片") {
                selectedItem = nil
                phase = .picking
            }
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
            .frame(height: 50)
            .frame(maxWidth: 200)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Spacer()
        }
        .padding(.horizontal, AppSpacing.xl)
    }

    // MARK: Analysis Pipeline

    private func analyze(item: PhotosPickerItem) async {
        phase = .analyzing

        guard let data = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: data)
        else {
            phase = .failed("无法读取图片，请重试")
            return
        }

        let analysis: TicketParser.ImageAnalysisResult
        do {
            analysis = try await Task.detached(priority: .userInitiated) {
                try TicketParser.analyzeImage(uiImage)
            }.value
        } catch {
            phase = .failed("图像分析失败：\(error.localizedDescription)")
            return
        }

        needsManualInput = !analysis.hasRecognizedContent

        // Free tier gate: max 5 imports per calendar month (centralized in StoreService)
        if StoreService.isAtFreeImportLimit(isPro: isPro, tickets: allTickets, history: achievements.ledger.events) {
            phase = .picking
            showProGate = true
            return
        }

        let ticket = TicketParser.parse(barcodeValue: analysis.barcodeValue, ocrText: analysis.ocrText, preferredType: preferredType)
        ticket.barcodeFormat = analysis.barcodeFormat
        ticket.sourceApp = "相册导入"

        // Preserve a manual fallback even when OCR/barcode recognition fails.
        ticket.thumbnailData = await thumbnailData(from: uiImage)

        let imageEvidence: Data? = LocalTicketIntelligence.supportsImages
            ? await Task.detached(priority: .utility) { LocalRecognitionImage.makeData(from: uiImage) }.value
            : nil
        importEvidence = LocalTicketEvidence(ocrText: analysis.ocrText, imageData: imageEvidence)
        phase = .confirmed
        detectedTicket = ticket
    }

    private func thumbnailData(from image: UIImage) async -> Data? {
        await Task.detached(priority: .utility) {
            // Preserve aspect ratio — max 400pt on the longer edge
            let maxSide: CGFloat = 400
            let scale = min(maxSide / image.size.width, maxSide / image.size.height)
            let targetSize = CGSize(
                width:  image.size.width  * scale,
                height: image.size.height * scale
            )
            return image.preparingThumbnail(of: targetSize)?.jpegData(compressionQuality: 0.75)
        }.value
    }
}
