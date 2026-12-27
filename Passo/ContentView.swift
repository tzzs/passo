import SwiftUI
import SwiftData

// MARK: - Tab Definition

enum AppTab: Int, CaseIterable {
    case tickets  = 0  // 票据（即将/全部 + 归档入口）
    case cards    = 1  // 卡包（会员/长期卡）
    case settings = 2  // 设置

    var title: String {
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
    @Environment(\.scenePhase) private var scenePhase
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
            if let banner = achievements.banner {
                AchievementUnlockBanner(banner: banner) {
                    achievements.dismissBanner()
                    selectedTab = .settings
                    showAchievements = true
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
            RecognitionConfirmView(ticket: ticket)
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
            if phase == .active { handleShareImport() }
        }
        .onChange(of: allTickets) { _, _ in
            pushTicketsToWatch()
        }
    }

    /// Pushes the active event tickets (upcoming first) to the paired Apple Watch
    /// over WatchConnectivity. Cards and archived items are excluded.
    private func pushTicketsToWatch() {
        let active = allTickets
            .filter { !$0.isCard && !$0.isInArchive }
            .sorted { ($0.eventDate ?? .distantFuture) < ($1.eventDate ?? .distantFuture) }
            .map(WatchTicketSnapshot.init)
        WatchSyncService.shared.sync(tickets: active)
    }

    private func handleShareImport() {
        guard activeSharePayload == nil, !showScanSheet, !showPhotoImport, !showOnboarding, manualTicket == nil,
              let payload = ShareImportService.nextPendingPayload() else { return }
        activeSharePayload = payload
        let ticket = TicketParser.parse(barcodeValue: payload.barcodeValue, ocrText: payload.ocrText)
        ticket.barcodeFormat = payload.barcodeFormat
        ticket.thumbnailData = payload.thumbnailData
        ticket.sourceApp = "共享扩展"
        shareImportTicket = ticket
    }

    private func finishShareImport() {
        if let activeSharePayload { ShareImportService.acknowledge(activeSharePayload) }
        activeSharePayload = nil
        handleShareImport()
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Ticket.self, inMemory: true)
}
