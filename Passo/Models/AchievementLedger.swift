import Foundation

/// Local product events only: no ticket title, URL, barcode or device identity.
struct AchievementEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case ticketImported, cardCreated, walletAdded, reminderSet, ticketUsed, ticketArchived
    }
    enum Source: String, Codable, Sendable { case live, backfill }

    let kind: Kind
    let ticketID: UUID
    let ticketTypeRaw: String
    let createdAt: Date
    let source: Source

    var key: String { "\(kind.rawValue):\(ticketID.uuidString)" }
}

struct AchievementDefinition: Identifiable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case starter = "起步", collection = "收藏", organization = "整理", scenario = "场景"
    }
    enum Rule: Sendable {
        case event(AchievementEvent.Kind)
        case distinctTypes
        case importMonths
        case ticketType(String)
    }

    let id: String
    let group: Group
    let name: String
    let description: String
    let icon: String
    let threshold: Int
    let points: Int
    let rule: Rule

    static let all: [Self] = [
        .init(id: "first-import", group: .starter, name: "初次收藏", description: "首次导入票据", icon: "ticket", threshold: 1, points: 10, rule: .event(.ticketImported)),
        .init(id: "first-card", group: .starter, name: "卡包新友", description: "首次创建会员卡", icon: "creditcard", threshold: 1, points: 10, rule: .event(.cardCreated)),
        .init(id: "first-wallet", group: .starter, name: "随身票夹", description: "首次添加到 Wallet", icon: "wallet.pass", threshold: 1, points: 10, rule: .event(.walletAdded)),
        .init(id: "first-reminder", group: .starter, name: "准时赴约", description: "首次设置提醒", icon: "bell", threshold: 1, points: 10, rule: .event(.reminderSet)),
        .init(id: "imports-5", group: .collection, name: "小小收藏家", description: "累计导入 5 张票据", icon: "tray.full", threshold: 5, points: 20, rule: .event(.ticketImported)),
        .init(id: "imports-20", group: .collection, name: "票据达人", description: "累计导入 20 张票据", icon: "tray.full", threshold: 20, points: 40, rule: .event(.ticketImported)),
        .init(id: "imports-50", group: .collection, name: "收藏大师", description: "累计导入 50 张票据", icon: "tray.full.fill", threshold: 50, points: 40, rule: .event(.ticketImported)),
        .init(id: "cards-3", group: .collection, name: "卡片收藏", description: "累计创建 3 张会员卡", icon: "creditcard", threshold: 3, points: 20, rule: .event(.cardCreated)),
        .init(id: "cards-10", group: .collection, name: "卡包丰富", description: "累计创建 10 张会员卡", icon: "creditcard.fill", threshold: 10, points: 40, rule: .event(.cardCreated)),
        .init(id: "types-3", group: .collection, name: "多彩旅程", description: "收藏 3 种票据", icon: "square.grid.2x2", threshold: 3, points: 20, rule: .distinctTypes),
        .init(id: "types-6", group: .collection, name: "全能收藏", description: "收藏 6 种票据", icon: "square.grid.3x3.fill", threshold: 6, points: 40, rule: .distinctTypes),
        .init(id: "first-used", group: .organization, name: "已赴约", description: "首次标记票据为已使用", icon: "checkmark.circle", threshold: 1, points: 10, rule: .event(.ticketUsed)),
        .init(id: "archives-5", group: .organization, name: "井然有序", description: "累计手动归档 5 张票据", icon: "archivebox", threshold: 5, points: 20, rule: .event(.ticketArchived)),
        .init(id: "months-2", group: .organization, name: "持续记录", description: "在两个不同月份导入票据", icon: "calendar", threshold: 2, points: 20, rule: .importMonths),
        .init(id: "first-movie", group: .scenario, name: "银幕之旅", description: "收藏首张电影票", icon: "film", threshold: 1, points: 10, rule: .ticketType("movie")),
        .init(id: "first-concert", group: .scenario, name: "现场时刻", description: "收藏首张演唱会票", icon: "music.mic", threshold: 1, points: 10, rule: .ticketType("concert")),
        .init(id: "first-train", group: .scenario, name: "启程", description: "收藏首张火车票", icon: "tram", threshold: 1, points: 10, rule: .ticketType("train")),
        .init(id: "first-scenic", group: .scenario, name: "探寻风景", description: "收藏首张景点门票", icon: "mountain.2", threshold: 1, points: 10, rule: .ticketType("scenic"))
    ]
}

struct AchievementProgress: Identifiable, Sendable {
    let definition: AchievementDefinition
    let count: Int
    let unlockedAt: Date?
    var id: String { definition.id }
    var unlocked: Bool { unlockedAt != nil }
}

struct AchievementLevel: Sendable {
    let number: Int
    let title: String
    let points: Int
    static let all: [Self] = [
        .init(number: 1, title: "新手票夹", points: 0),
        .init(number: 2, title: "票据管家", points: 30),
        .init(number: 3, title: "城市收藏家", points: 80),
        .init(number: 4, title: "出行策展人", points: 150),
        .init(number: 5, title: "Passo 大师", points: 260)
    ]
}

/// Persisted separately from the shared SwiftData ticket schema. The Widget
/// keeps opening the original store without schema migration. Sync is deferred.
struct AchievementLedger: Codable, Sendable {
    private(set) var events: [AchievementEvent] = []
    private(set) var announced: Set<String> = []

    /// Backfill is repeatable, but never awards another banner.
    mutating func recover(_ recovered: [AchievementEvent]) {
        append(recovered)
        announced.formUnion(progress.filter(\.unlocked).map(\.id))
    }

    /// Returns only newly unlocked achievement IDs. Repeated actions are no-ops.
    mutating func record(_ live: [AchievementEvent]) -> [String] {
        let previouslyUnlocked = Set(progress.filter(\.unlocked).map(\.id))
        append(live)
        let unlocked = progress.filter { $0.unlocked && !previouslyUnlocked.contains($0.id) && !announced.contains($0.id) }.map(\.id)
        announced.formUnion(unlocked)
        return unlocked
    }

    private mutating func append(_ additions: [AchievementEvent]) {
        var known = Set(events.map(\.key))
        for event in additions where known.insert(event.key).inserted { events.append(event) }
    }

    var progress: [AchievementProgress] {
        let sorted = events.sorted { ($0.createdAt, $0.key) < ($1.createdAt, $1.key) }
        let imports = sorted.filter { $0.kind == .ticketImported }
        let calendar = Calendar(identifier: .gregorian)
        return AchievementDefinition.all.map { rule in
            var matching: [AchievementEvent]
            switch rule.rule {
            case .event(let kind): matching = sorted.filter { $0.kind == kind }
            case .ticketType(let type): matching = imports.filter { $0.ticketTypeRaw == type }
            case .distinctTypes:
                var seen = Set<String>()
                matching = imports.filter { seen.insert($0.ticketTypeRaw).inserted }
            case .importMonths:
                var seen = Set<DateComponents>()
                matching = imports.filter { seen.insert(calendar.dateComponents([.year, .month], from: $0.createdAt)).inserted }
            }
            return AchievementProgress(definition: rule, count: min(matching.count, rule.threshold),
                unlockedAt: matching.count >= rule.threshold ? matching[rule.threshold - 1].createdAt : nil)
        }
    }

    var score: Int { progress.filter(\.unlocked).reduce(0) { $0 + $1.definition.points } }
    var level: AchievementLevel { AchievementLevel.all.last { score >= $0.points } ?? AchievementLevel.all[0] }
    var latest: AchievementProgress? {
        progress.filter(\.unlocked).max { ($0.unlockedAt ?? .distantPast, $0.id) < ($1.unlockedAt ?? .distantPast, $1.id) }
    }
}
