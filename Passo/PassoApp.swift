import SwiftUI
import SwiftData

@main
struct PassoApp: App {
    @AppStorage("isPro")             private var isPro = false
    @AppStorage("iCloudSyncEnabled") private var iCloudSyncEnabled = true

    private let store = StoreService.shared

    // Singleton container — SwiftData's SQLite store must not be reopened on every body evaluation.
    static let sharedContainer: ModelContainer = makeContainer()

    /// CloudKit container identifier declared in `Passo.entitlements`.
    static let cloudKitContainerID = "iCloud.com.passo.app"

    /// App Group identifier — the SwiftData store lives here so extensions
    /// (Widget, Share) read the same database as the app.
    static let appGroupID = "group.com.passo.app"

    /// Builds the SwiftData container, enabling CloudKit mirroring only when the
    /// user is Pro AND has the iCloud sync toggle on. The decision is made once at
    /// launch — SwiftData cannot hot-swap a container's CloudKit backing at runtime,
    /// which is why Settings shows a "takes effect after restart" note.
    static func makeContainer() -> ModelContainer {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-photo-qa") {
            let folder = URL.applicationSupportDirectory.appending(path: "Passo/UITestPhoto")
            do {
                if ProcessInfo.processInfo.arguments.contains("-uitest-reset-photo-qa"),
                   FileManager.default.fileExists(atPath: folder.path) {
                    try FileManager.default.removeItem(at: folder)
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try ModelContainer(for: Ticket.self, configurations: ModelConfiguration(
                    url: folder.appending(path: "UITest.store"), cloudKitDatabase: .none
                ))
            } catch { fatalError("Unable to create isolated photo store: \(error)") }
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-system-share") {
            let folder = URL.applicationSupportDirectory.appending(path: "Passo/UITestSystemShare")
            do {
                if ProcessInfo.processInfo.arguments.contains("-uitest-reset-system-share"),
                   FileManager.default.fileExists(atPath: folder.path) {
                    try FileManager.default.removeItem(at: folder)
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try ModelContainer(for: Ticket.self, configurations: ModelConfiguration(
                    url: folder.appending(path: "UITest.store"), cloudKitDatabase: .none
                ))
            } catch { fatalError("Unable to create isolated system-share store: \(error)") }
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-share-fixture") {
            let folder = URL.applicationSupportDirectory.appending(path: "Passo/UITestShareQueue")
            do {
                if ProcessInfo.processInfo.arguments.contains("-uitest-reset-share-fixture") {
                    if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
                    let queue = folder.appending(path: "pending_imports")
                    try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
                    let imagePayload = ["barcode": "synthetic-image", "ocr": "Synthetic Film Ticket", "thumbnail": Data([42]).base64EncodedString()]
                    let urlPayload = ["barcode": "https://example.invalid/synthetic-ticket", "ocr": "Synthetic Web Ticket"]
                    for (index, fields) in [imagePayload, urlPayload].enumerated() {
                        let file = queue.appending(path: "\(index)-\(UUID().uuidString).json")
                        try JSONSerialization.data(withJSONObject: fields).write(to: file, options: .atomic)
                    }
                }
                let configuration = ModelConfiguration(url: folder.appending(path: "UITest.store"), cloudKitDatabase: .none)
                return try ModelContainer(for: Ticket.self, configurations: configuration)
            } catch { fatalError("Unable to create isolated share fixture: \(error)") }
        }
        // Every ordinary UI test gets an isolated, fresh store, not the app's
        // real/shared database. Special persistence fixtures above opt in to disk.
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            do { return try ModelContainer(for: Ticket.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) }
            catch { fatalError("Unable to create isolated test store: \(error)") }
        }
        #endif
        // Read straight from UserDefaults — @AppStorage isn't reachable from this
        // static context. Mirror the @AppStorage defaults: sync on, Pro off.
        let syncEnabled = UserDefaults.standard.object(forKey: "iCloudSyncEnabled") as? Bool ?? true
        let isPro       = UserDefaults.standard.bool(forKey: "isPro")
        let useCloudKit = syncEnabled && isPro

        // The App Group container can be absent — e.g. a Simulator unit-test host
        // built with CODE_SIGNING_ALLOWED=NO has no embedded entitlements. SwiftData
        // *fatalErrors* (it does not throw) when it can't find the group container,
        // so a try/catch fallback can't save us — we must detect availability up
        // front and fall back to a local store. (On device / signed builds the
        // group is present and the Widget shares this same store.)
        let groupAvailable = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
        let groupContainer: ModelConfiguration.GroupContainer = groupAvailable
            ? .identifier(appGroupID)
            : .none

        let cloudDatabase: ModelConfiguration.CloudKitDatabase = useCloudKit
            ? .private(cloudKitContainerID)
            : .none
        let config = ModelConfiguration(groupContainer: groupContainer, cloudKitDatabase: cloudDatabase)

        do {
            return try ModelContainer(for: Ticket.self, configurations: config)
        } catch {
            // CloudKit can still fail to initialize (no signed-in iCloud account,
            // Simulator without iCloud, schema mismatch). Rather than crash and lock
            // the user out of their tickets, fall back to a local-only store.
            if useCloudKit,
               let local = try? ModelContainer(
                   for: Ticket.self,
                   configurations: ModelConfiguration(groupContainer: groupContainer, cloudKitDatabase: .none)
               ) {
                return local
            }
            fatalError("SwiftData: cannot create ModelContainer – \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                #if DEBUG && targetEnvironment(simulator)
                // Local QA only. There is no public API to identify what the
                // physical sensor aperture hides; never enable on hardware.
                .overlay {
                    if ProcessInfo.processInfo.arguments.contains("-uitest-screenshot-brand-probe"),
                       ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone18,1" {
                        GeometryReader { proxy in
                            if proxy.size.height > proxy.size.width,
                               proxy.size.width >= 390 && proxy.size.width <= 430 {
                                Text("Passo")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 60, height: 12)
                                    .position(x: proxy.size.width / 2, y: 29)
                            }
                        }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                #endif
                .environmentObject(store)
                .task { await store.refreshEntitlements() }
                .task {
                    #if DEBUG
                    seedPreviewDataIfNeeded()
                    #endif
                    if let tickets = try? PassoApp.sharedContainer.mainContext.fetch(FetchDescriptor<Ticket>()) {
                        AchievementService.shared.recover(tickets: tickets)
                    }
                }
                .onOpenURL { url in
                    // passo://import — triggered by Share Extension hand-off
                    guard url.scheme == "passo", url.host == "import" else { return }
                    NotificationCenter.default.post(name: .passoShareImport, object: nil)
                }
        }
        .modelContainer(PassoApp.sharedContainer)
    }

    #if DEBUG
    private func seedPreviewDataIfNeeded() {
        let ctx = PassoApp.sharedContainer.mainContext
        // Base preview fixtures only on a fresh store.
        if !ProcessInfo.processInfo.arguments.contains("-uitest-empty"),
           !ProcessInfo.processInfo.arguments.contains("-uitest-share-fixture"),
           !ProcessInfo.processInfo.arguments.contains("-uitest-system-share"),
           (try? ctx.fetchCount(FetchDescriptor<Ticket>())) == 0 {
            for type in TicketType.allCases {
                ctx.insert(Ticket.preview(type))
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-undated") {
            let fixture = Ticket.preview(.generic)
            fixture.title = "UI test undated ticket"
            fixture.eventDate = nil
            fixture.expiresAt = nil
            ctx.insert(fixture)
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-reminder") {
            let fixture = Ticket.preview(.movie)
            fixture.title = "QA reminder fixture"
            fixture.eventDate = Date(timeIntervalSinceNow: 3 * 86_400)
            fixture.expiresAt = Date(timeIntervalSinceNow: 3 * 86_400 + 3600)
            fixture.reminderEnabled = true
            fixture.reminderDate = Date(timeIntervalSinceNow: 86_400)
            ctx.insert(fixture)
        }
        // UI-test hook: guarantee a deterministic expired ticket so the renewal
        // flow can be exercised regardless of prior simulator state.
        if ProcessInfo.processInfo.arguments.contains("-uitest-seed-expired") {
            let marker = "已过期电影票"
            let existing = (try? ctx.fetchCount(
                FetchDescriptor<Ticket>(predicate: #Predicate { $0.title == marker })
            )) ?? 0
            if existing == 0 {
                let expired = Ticket.preview(.movie)
                expired.title = marker
                expired.eventDate = Date(timeIntervalSinceNow: -2 * 86_400)
                expired.expiresAt = Date(timeIntervalSinceNow: -86_400)
                ctx.insert(expired)
            }
        }
        try? ctx.save()
    }
    #endif
}
