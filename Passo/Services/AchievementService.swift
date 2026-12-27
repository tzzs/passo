import Foundation
import SwiftUI
import OSLog

@MainActor
final class AchievementService: ObservableObject {
    static let shared = AchievementService()
    @Published private(set) var ledger = AchievementLedger()
    @Published private(set) var banner: Banner?
    @Published private(set) var storageUnavailable = false

    struct Banner: Identifiable, Equatable {
        let id = UUID()
        let achievementIDs: [String]
    }

    private let fileURL: URL?
    private var canWrite = true
    private let logger = Logger(subsystem: "com.passo.app", category: "Achievements")
    private var hideTask: Task<Void, Never>?

    init(fileURL: URL? = nil, inMemory: Bool = ProcessInfo.processInfo.arguments.contains("-uitest")) {
        self.fileURL = inMemory ? nil : (fileURL ?? URL.applicationSupportDirectory.appending(path: "Passo/achievements-v1.json"))
        guard let target = self.fileURL, FileManager.default.fileExists(atPath: target.path) else { return }
        do {
            ledger = try JSONDecoder().decode(AchievementLedger.self, from: Data(contentsOf: target))
        } catch {
            // Preserve an unreadable ledger, rather than overwriting historical achievements.
            storageUnavailable = true
            canWrite = false
            logger.error("Existing achievement data could not be loaded")
        }
    }

    func recover(tickets: [Ticket]) {
        var candidate = ledger
        candidate.recover(tickets.flatMap { ticket in
            var kinds: [AchievementEvent.Kind] = [.ticketImported]
            if ticket.isCard { kinds.append(.cardCreated) }
            if ticket.isAddedToWallet { kinds.append(.walletAdded) }
            if ticket.reminderEnabled { kinds.append(.reminderSet) }
            if ticket.isUsed { kinds.append(.ticketUsed) }
            if ticket.isArchived { kinds.append(.ticketArchived) }
            return kinds.map { makeEvent($0, ticket: ticket, source: .backfill) }
        })
        save(candidate)
    }

    func record(_ kinds: [AchievementEvent.Kind], ticket: Ticket) {
        var candidate = ledger
        let unlockedIDs = candidate.record(kinds.map { makeEvent($0, ticket: ticket, source: .live) })
        guard save(candidate), !unlockedIDs.isEmpty else { return }
        let ids = Array(Set((banner?.achievementIDs ?? []) + unlockedIDs)).sorted()
        let current = Banner(achievementIDs: ids)
        banner = current
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, self?.banner?.id == current.id else { return }
            self?.banner = nil
        }
    }

    func dismissBanner() {
        hideTask?.cancel()
        banner = nil
    }

    private func makeEvent(_ kind: AchievementEvent.Kind, ticket: Ticket, source: AchievementEvent.Source) -> AchievementEvent {
        let date: Date
        if kind == .ticketImported || kind == .cardCreated {
            date = ticket.importedAt
        } else if kind == .ticketArchived || kind == .ticketUsed {
            date = ticket.archivedAt ?? ticket.importedAt
        } else {
            date = source == .live ? Date() : ticket.importedAt
        }
        return AchievementEvent(kind: kind, ticketID: ticket.id, ticketTypeRaw: ticket.ticketType.rawValue, createdAt: date, source: source)
    }

    @discardableResult
    private func save(_ candidate: AchievementLedger) -> Bool {
        guard canWrite else { return false }
        // Repeated recovery does not require touching disk or waking observers.
        guard candidate.events != ledger.events || candidate.announced != ledger.announced else { return true }
        do {
            if let fileURL {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(candidate).write(to: fileURL, options: .atomic)
            }
            ledger = candidate
            storageUnavailable = false
            return true
        } catch {
            storageUnavailable = true
            logger.error("Achievement update could not be stored")
            return false
        }
    }
}
