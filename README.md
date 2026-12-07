# Passo

English | [简体中文](README_CN.md)

Passo is an iPhone ticket wallet app built with SwiftUI, SwiftData, Vision, PassKit, and StoreKit 2. It keeps event tickets and long-lived membership cards in one local wallet, with import flows from camera scan, photo library, screenshots, manual entry, and the system Share Extension.

## Feature Overview

- Tickets tab: Apple Wallet-style ticket stack for event tickets, with Upcoming / All filters, search, type filters, today's ticket badge, swipe-to-mark-used, and swipe-to-delete.
- Cards tab: dedicated membership-card wallet with stacked card presentation, card-focused import entry points, expiry highlighting, and access to the shared archive.
- Archive: unified archive for expired, used, and manually archived tickets and cards, reachable from both Tickets and Cards.
- Multiple ticket types: `movie`, `concert`, `train`, `member`, `scenic`, and `generic`, each with its own theme and field layout.
- Local recognition: Vision handles barcode detection and OCR, while `TicketParser` classifies ticket type and extracts fields.
- Multiple import channels: camera scan, photo import, screenshot quick import, manual entry, and Share Extension import.
- Wallet integration: the client builds PassKit `pass.json`, sends it to a remote signing node, receives a `.pkpass`, and presents the system Wallet add-pass flow.
- Reminders and cleanup: supports ticket reminders and cleanup for expired or used tickets.
- Pro features: StoreKit 2 entitlement state is stored in `@AppStorage("isPro")` and used to gate capabilities such as iCloud sync.

## Project Structure

```text
Passo/
  Components/        # Reusable views such as GlassCardView and TicketCardView
  Models/            # SwiftData Ticket model and TicketType
  Services/          # Camera, recognition, import, signing, Wallet, StoreKit, reminders
  Theme/             # AppTheme, AppSpacing, AppAnimation, Color(hex:)
  Views/
    Detail/          # Ticket detail and Wallet actions
    Scan/            # Scanner, photo import, recognition confirmation
    Settings/        # Settings, Pro, screenshot import
    Wallet/          # Tickets, cards, and archive views
  ContentView.swift  # Tab container and import presentation coordinator
  PassoApp.swift     # App entry and SwiftData ModelContainer

PassoShareExtension/
  ShareViewController.swift

PassoTests/          # Unit tests for model, parser, quota, palette, and PassKit JSON behavior
PassoUITests/        # UI smoke tests using accessibility identifiers
Docs/                # UI and development guidelines
```

## Architecture

- `PassoApp.swift` is the app entry point. It creates the shared SwiftData `ModelContainer`, injects `StoreService`, and handles `passo://import` callbacks from the Share Extension.
- `ContentView.swift` is the root view with three tabs: Tickets, Cards, and Settings. The `+` menus present photo import, camera scan, or a blank `RecognitionConfirmView` for manual entry.
- `WalletView.swift` shows event tickets only (`!isCard && !isInArchive`) and owns the Upcoming / All segmented experience.
- `CardWalletView.swift` shows long-lived membership cards (`ticketType == .member`) in a dedicated card wallet.
- `ArchiveView.swift` is shared by ticket and card flows and groups expired, used, and manually archived items.
- The data model is centered on `Ticket`. `TicketType` is persisted through `ticketTypeRaw: String` and rehydrated through a computed property.
- `Ticket.isCard`, `Ticket.isInArchive`, `Ticket.canRestore`, and `Ticket.isExpiringSoon` drive wallet bucketing and restore behavior.
- Visual themes are driven by `TicketType.theme`; card components read `ticket.ticketType.theme` for gradients and accent colors.
- The PassKit flow is `Ticket` -> `TicketSnapshot` -> `PassBuilder.buildPassJSON(...)` -> `SigningService.sign(...)` -> `WalletPresenter`.

## Requirements

- macOS with Xcode 16 or later
- iOS 17 or later simulator / device
- SwiftUI + SwiftData project with no external package manager dependency
- XcodeGen if you need to regenerate `Passo.xcodeproj` from `project.yml`
- A valid Apple Developer signing identity for full device validation of Wallet, camera, push notifications, iCloud, and StoreKit capabilities

## Local Development

1. Open `Passo.xcodeproj` in Xcode.
2. Select the `Passo` scheme.
3. Select an iOS 17+ simulator or signed physical device.
4. Run with `⌘R`.

The checked-in Xcode project is the source used for normal development. The project is also described by `project.yml`; when changing target membership or project metadata, update `project.yml`, run `xcodegen generate`, and review the generated `Passo.xcodeproj` before committing.

For command-line validation, mirror CI as closely as possible:

```sh
plutil -lint Passo/Info.plist PassoShareExtension/Info.plist Passo/Passo.entitlements PassoShareExtension/PassoShareExtension.entitlements
xcodebuild -list -project Passo.xcodeproj
xcodebuild -quiet build -project Passo.xcodeproj -scheme Passo -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO
xcodebuild -quiet build -project Passo.xcodeproj -scheme PassoShareExtension -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO
```

`PassoTests` and `PassoUITests` are wired into the `Passo` scheme for local Xcode test runs. CI currently validates project metadata and builds the app plus Share Extension without signing.

## Required Configuration

Before release or full physical-device validation, confirm these settings:

- Development Team: set `DEVELOPMENT_TEAM` for app and extension targets before device builds.
- App Group: `group.com.passo.app`, used for handoff between the Share Extension and the main app.
- URL Scheme: `passo://import`, used by the Share Extension to open the main app.
- Pass Type Identifier: `pass.com.passo.ticket`.
- Pass signing nodes:
  - Domestic: `https://sign.passo.cn/api/sign`
  - Overseas: `https://passo-sign.workers.dev/api/sign`
- StoreKit products:
  - `com.passo.pro.monthly`
  - `com.passo.pro.yearly`
- iCloud sync: Pro-gated and enabled through the user-facing toggle; takes effect after relaunch.
- Capabilities:
  - Push Notifications
  - In-App Purchase
  - iCloud + CloudKit
  - App Groups
  - Background Modes / Location updates

## Conventions

Repository conventions for agents and contributors live in `AGENTS.md`; the rules CI enforces are defined in `scripts/lint_agent_rules.py`. Commit subjects follow Conventional Commits (CI-enforced).

## Known Follow-Ups

- Deploy the remote Pass signing service and connect real certificates.
- Create the CloudKit container and App Store Connect subscription products in Apple developer services.
- Validate Wallet open / handoff behavior on a physical device.
- Verify Share Extension embedding, iCloud sync behavior, and pass signing end to end on a physical device.
- Replace placeholder Pro upgrade content once App Store Connect products exist.
