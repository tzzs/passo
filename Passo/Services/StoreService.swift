import StoreKit
import SwiftUI

// MARK: - Store Service

/// Handles StoreKit 2 product loading, purchases, and entitlement verification.
@MainActor
final class StoreService: ObservableObject {

    static let shared = StoreService()

    @Published var products: [Product] = []
    @Published var purchasedIDs: Set<String> = []
    @Published var isLoading = false
    @Published var purchaseError: String?

    var isPro: Bool { !purchasedIDs.isEmpty }

    static let productIDs = [
        "com.passo.pro.monthly",
        "com.passo.pro.yearly"
    ]

    private nonisolated(unsafe) var transactionListener: Task<Void, Never>?

    init() {
        transactionListener = listenForTransactions()
    }

    deinit { transactionListener?.cancel() }

    // MARK: - Load

    func load() async {
        isLoading = true
        defer { isLoading = false }
        products = (try? await Product.products(for: Self.productIDs))?.sorted {
            $0.id.contains("monthly") && !$1.id.contains("monthly")
        } ?? []
        await refreshEntitlements()
    }

    // MARK: - Purchase

    func purchase(_ product: Product) async {
        purchaseError = nil
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try verification.payloadValue
                purchasedIDs.insert(transaction.productID)
                await transaction.finish()
                syncProStatus()
            case .userCancelled:
                break
            case .pending:
                purchaseError = "购买待确认，请稍后检查"
            @unknown default:
                break
            }
        } catch {
            purchaseError = error.localizedDescription
        }
    }

    // MARK: - Restore

    func restore() async {
        isLoading = true
        defer { isLoading = false }
        purchaseError = nil
        do { try await AppStore.sync() }
        catch { purchaseError = error.localizedDescription }
        await refreshEntitlements()
    }

    // MARK: - Entitlements

    func refreshEntitlements() async {
        var ids: Set<String> = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let tx) = result else { continue }
            if !tx.isUpgraded, tx.revocationDate == nil, Self.productIDs.contains(tx.productID) { ids.insert(tx.productID) }
        }
        purchasedIDs = ids
        syncProStatus()
    }

    // MARK: - Private

    private func syncProStatus() {
        UserDefaults.standard.set(isPro, forKey: "isPro")
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let tx) = result else { continue }
                await tx.finish()
                await self?.refreshEntitlements()
            }
        }
    }
}

// MARK: - Free Import Quota

extension StoreService {
    /// Free tier allows this many imports per calendar month.
    nonisolated static let freeMonthlyImportLimit = 5

    /// Imports still available this calendar month (`.max` when Pro).
    /// Pure + `nonisolated` so every import entry point shares one definition
    /// and the rule stays unit-testable without MainActor friction.
    nonisolated static func remainingFreeImports(isPro: Bool, tickets: [Ticket], history: [AchievementEvent] = [], now: Date = Date()) -> Int {
        guard !isPro else { return .max }
        let cal = Calendar.current
        let startOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        let liveIDs = tickets.filter { $0.importedAt >= startOfMonth && $0.importedAt <= now }.map(\.id)
        let historyIDs = history.filter {
            $0.kind == .ticketImported && $0.createdAt >= startOfMonth && $0.createdAt <= now
        }.map(\.ticketID)
        // Union avoids double counting live rows; history preserves imports after
        // deletion. Existing ledgers already record imports and backfill old rows.
        return max(0, freeMonthlyImportLimit - Set(liveIDs + historyIDs).count)
    }

    nonisolated static func isAtFreeImportLimit(isPro: Bool, tickets: [Ticket], history: [AchievementEvent] = [], now: Date = Date()) -> Bool {
        remainingFreeImports(isPro: isPro, tickets: tickets, history: history, now: now) <= 0
    }
}
