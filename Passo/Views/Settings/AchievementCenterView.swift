import SwiftUI

struct AchievementCenterView: View {
    @ObservedObject var service: AchievementService = .shared

    var body: some View {
        let ledger = service.ledger
        let progress = ledger.progress
        List {
            Section {
                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Label(String(localized: "等级 \(ledger.level.number)"), systemImage: "seal.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                    Text(LocalizedStringKey(ledger.level.title))
                        .font(.title2.bold())
                        .accessibilityIdentifier("achievementLevel")
                    Text("\(progress.filter(\.unlocked).count) / \(progress.count) 个成就 · \(ledger.score) 积分")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let next = AchievementLevel.all.first(where: { $0.number == ledger.level.number + 1 }) {
                        ProgressView(value: Double(ledger.score - ledger.level.points), total: Double(next.points - ledger.level.points))
                        Text("距离下一等级还有 \(next.points - ledger.score) 积分")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("已达到最高等级").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, AppSpacing.sm)
                Text("成就记录仅保存在此设备，不影响任何功能的使用。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if service.storageUnavailable {
                    Label("无法读取或保存成就记录，请稍后重试。票据不受影响。", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(AchievementDefinition.Group.allCases, id: \.self) { group in
                Section {
                    ForEach(progress.filter { $0.definition.group == group }) { entry in
                        AchievementProgressRow(progress: entry)
                    }
                } header: {
                    Text(LocalizedStringKey(group.rawValue))
                        .accessibilityIdentifier("achievementGroup.\(group)")
                }
            }
        }
        .navigationTitle("成就")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AchievementProgressRow: View {
    let progress: AchievementProgress

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: progress.definition.icon)
                .font(.title3)
                .foregroundStyle(progress.unlocked ? Color.accentColor : Color.secondary)
                .frame(width: 44, height: 44)
                .background(.quaternary, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(LocalizedStringKey(progress.definition.name)).font(.headline)
                Text(LocalizedStringKey(progress.definition.description)).font(.caption).foregroundStyle(.secondary)
                ProgressView(value: Double(progress.count), total: Double(progress.definition.threshold))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: AppSpacing.xs) {
                Image(systemName: progress.unlocked ? "checkmark.seal.fill" : "lock")
                    .foregroundStyle(progress.unlocked ? Color.accentColor : Color.secondary)
                Text("\(progress.count) / \(progress.definition.threshold)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, AppSpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityValue(progress.unlocked ? Text("已解锁") : Text("未解锁"))
    }
}

struct AchievementUnlockBanner: View {
    let banner: AchievementService.Banner
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Color.accentColor)
                    .font(.title2)
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("成就已解锁").font(.subheadline.bold())
                    if banner.achievementIDs.count == 1,
                       let definition = AchievementDefinition.all.first(where: { $0.id == banner.achievementIDs[0] }) {
                        Text(LocalizedStringKey(definition.name)).font(.caption)
                    } else {
                        Text("解锁 \(banner.achievementIDs.count) 个新成就").font(.caption)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption)
            }
            .padding(AppSpacing.md)
            .foregroundStyle(.primary)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
            .shadow(radius: AppSpacing.sm)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("achievementUnlockBanner")
        .padding(.horizontal, AppSpacing.md)
    }
}
