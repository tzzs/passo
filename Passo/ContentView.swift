import SwiftUI
import SwiftData

// MARK: - Tab Definition

enum AppTab: Int, CaseIterable {
    case tickets  = 0  // 票据（即将/全部 + 归档入口）
    case cards    = 1  // 卡包（会员/长期卡）
    case settings = 2  // 设置

    var title: LocalizedStringKey {
        switch self {
        case .tickets:  return "票据"
        case .cards:    return "卡包"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .tickets:  return "ticket"
        case .cards:    return "creditcard"
        case .settings: return "gearshape"
        }
    }
}

// MARK: - Content View

struct ContentView: View {
    @ObservedObject private var achievements = AchievementService.shared
    @State private var showAchievements = false
    @State private var selectedTab:      AppTab = .tickets
    @State private var showScanSheet     = false  // ScanView fullScreenCover
    @State private var showPhotoImport   = false  // PhotoImportView sheet
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var didResolveShare = false
    @State private var shareDeferred = false
    @State private var activeSharePayload: ShareImportService.Payload?
    @State private var shareImportTicket: Ticket?
    @State private var manualTicket: Ticket?
    // Carries the import source's preferred type into the confirm step:
    // card-wallet imports default an unrecognized result to .member.
    @State private var importPreferredType: TicketType?

    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var showOnboarding = false

    // Badge: today's active ticket count shown on the 即将 tab
    @Query private var allTickets: [Ticket]
    private var todayBadgeCount: Int {
        allTickets.filter { $0.isToday && !$0.isCard && !$0.isInArchive }.count
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            WalletView(
                onScanTapped:  { importPreferredType = nil; showScanSheet = true },
                onPhotoTapped: { importPreferredType = nil; showPhotoImport = true },
                onManualTapped: { manualTicket = Ticket() }
            )
            .tabItem { Label(AppTab.tickets.title, systemImage: AppTab.tickets.icon) }
            .badge(todayBadgeCount > 0 ? todayBadgeCount : 0)
            .tag(AppTab.tickets)

            CardWalletView(
                onScanTapped:  { importPreferredType = .member; showScanSheet = true },
                onPhotoTapped: { importPreferredType = .member; showPhotoImport = true },
                onManualTapped: { manualTicket = Ticket(ticketType: .member) }
            )
            .tabItem { Label(AppTab.cards.title, systemImage: AppTab.cards.icon) }
            .tag(AppTab.cards)

            SettingsView(showAchievements: $showAchievements)
                .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.icon) }
                .tag(AppTab.settings)
        }
        .overlay(alignment: .top) {
            if !showScanSheet, !showPhotoImport, !showOnboarding, manualTicket == nil, shareImportTicket == nil {
                VStack(spacing: AppSpacing.sm) {
                    if let banner = achievements.banner {
                        AchievementUnlockBanner(banner: banner) {
                            achievements.dismissBanner()
                            selectedTab = .settings
                            showAchievements = true
                        }
                    }
                    if shareDeferred {
                        Button {
                            handleShareImport()
                        } label: {
                            Label("继续确认共享导入", systemImage: "square.and.arrow.down")
                                .padding(AppSpacing.sm)
                                .frame(maxWidth: .infinity)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .accessibilityIdentifier("resumeShareImport")
                    }
                }
                .padding(.top, AppSpacing.sm)
            }
        }
        .fullScreenCover(isPresented: $showScanSheet, onDismiss: handleShareImport) {
            ScanView(preferredType: importPreferredType)
        }
        .sheet(isPresented: $showPhotoImport, onDismiss: handleShareImport) {
            PhotoImportView(preferredType: importPreferredType)
        }
        // Share-extension import path — ticket arrives via passo:// URL or NSNotification
        .sheet(item: $shareImportTicket, onDismiss: finishShareImport) { ticket in
            RecognitionConfirmView(
                ticket: ticket,
                importEvidence: activeSharePayload.map { LocalTicketEvidence(ocrText: $0.ocrText, imageData: $0.recognitionImageData) },
                onShareResolved: resolveShareImport,
                shareNeedsManualInput: activeSharePayload.map { $0.barcodeValue.isEmpty && $0.ocrText.count <= 10 } ?? false
            )
        }
        // Manual create — empty ticket from the + menu's "手动新建"
        .sheet(item: $manualTicket, onDismiss: handleShareImport) { ticket in
            RecognitionConfirmView(ticket: ticket)
        }
        .onReceive(NotificationCenter.default.publisher(for: .passoShareImport)) { _ in
            handleShareImport()
        }
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: handleShareImport) {
            OnboardingView { hasSeenOnboarding = true; showOnboarding = false }
        }
        .onAppear {
            // First-launch onboarding — skipped in UI tests for a deterministic start.
            if !hasSeenOnboarding,
               !ProcessInfo.processInfo.arguments.contains("-uitest") {
                showOnboarding = true
            }
            // Handle import if app was cold-launched via passo:// URL scheme
            handleShareImport()
            pushTicketsToWatch()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                handleShareImport()
                pushTicketsToWatch()
            }
        }
        .onChange(of: activeWatchTickets) { _, snapshots in
            WatchSyncService.shared.sync(tickets: snapshots)
        }
    }

    /// Pushes the active event tickets (upcoming first) to the paired Apple Watch
    /// over WatchConnectivity. Cards and archived items are excluded.
    private var activeWatchTickets: [WatchTicketSnapshot] {
        allTickets
            .filter { !$0.isCard && !$0.isInArchive }
            .sorted {
                let a = $0.eventDate ?? .distantFuture
                let b = $1.eventDate ?? .distantFuture
                return a == b ? $0.id.uuidString < $1.id.uuidString : a < b
            }
            .map(WatchTicketSnapshot.init)
    }

    private func pushTicketsToWatch() {
        WatchSyncService.shared.sync(tickets: activeWatchTickets)
    }

    private func handleShareImport() {
        guard activeSharePayload == nil, !showScanSheet, !showPhotoImport, !showOnboarding, manualTicket == nil else { return }
        while let payload = ShareImportService.nextPendingPayload() {
            // Only skip a payload after a successful persisted save. Do not use
            // barcode/date heuristics: distinct shares can legitimately match.
            let ticketID = payload.ticketID
            let descriptor = FetchDescriptor<Ticket>(predicate: #Predicate { $0.id == ticketID })
            do {
                if try modelContext.fetchCount(descriptor) > 0 {
                    guard ShareImportService.acknowledge(payload) else {
                        shareDeferred = true
                        return
                    }
                    continue
                }
            } catch {
                shareDeferred = true
                return
            }
            activeSharePayload = payload
            shareDeferred = false
            didResolveShare = false
            let ticket = TicketParser.parse(barcodeValue: payload.barcodeValue, ocrText: payload.ocrText)
            ticket.id = ticketID
            ticket.barcodeFormat = payload.barcodeFormat
            ticket.thumbnailData = payload.thumbnailData
            ticket.sourceApp = "共享扩展"
            shareImportTicket = ticket
            return
        }
        shareDeferred = false
    }

    /// A successful save or explicit discard consumes the payload immediately.
    /// Leaving the sheet or terminating the app does *not* consume a draft.
    private func resolveShareImport() {
        guard let payload = activeSharePayload else { return }
        didResolveShare = ShareImportService.acknowledge(payload)
    }

    private func finishShareImport() {
        activeSharePayload = nil
        if didResolveShare {
            didResolveShare = false
            handleShareImport()
        } else {
            shareDeferred = true
        }
    }

}

#Preview {
    ContentView()
        .modelContainer(for: Ticket.self, inMemory: true)
}
