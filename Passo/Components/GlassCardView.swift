import SwiftUI

// MARK: - Glass Card

/// Glassmorphism container: .ultraThinMaterial + 1pt highlight stroke + multi-layer shadow.
/// Mirrors the GlassCard component in the design prototype.
struct GlassCardView<Content: View>: View {
    let isDark: Bool
    let glowColor: Color?
    /// Skip `.ultraThinMaterial` — it fades to grey once a host `rotation3DEffect` pushes the view into an offscreen buffer.
    let useStaticBackground: Bool
    let content: () -> Content

    init(
        isDark: Bool = true,
        glowColor: Color? = nil,
        useStaticBackground: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isDark              = isDark
        self.glowColor           = glowColor
        self.useStaticBackground = useStaticBackground
        self.content             = content
    }

    var body: some View {
        ZStack(alignment: .top) {
            content()
                .background(glassFill)
                .clipShape(RoundedRectangle(cornerRadius: AppSpacing.radiusCard))
                .overlay(
                    RoundedRectangle(cornerRadius: AppSpacing.radiusCard)
                        .strokeBorder(
                            Color.white.opacity(isDark ? 0.15 : 0.45),
                            lineWidth: 1
                        )
                )
                .shadow(
                    color: glowColor?.opacity(0.27) ?? Color.black.opacity(isDark ? 0.3 : 0.08),
                    radius: 20,
                    x: 0, y: 8
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.2 : 0.04),
                    radius: 4,
                    x: 0, y: 2
                )

            // Top 1pt highlight line (inset from edges)
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(isDark ? 0.2 : 0.6))
                .frame(height: 1)
                .padding(.horizontal, AppSpacing.sm)
                .padding(.top, 0)
        }
    }

    @ViewBuilder
    private var glassFill: some View {
        if useStaticBackground {
            ZStack {
                isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.55)
                if isDark {
                    LinearGradient(
                        colors: [Color.white.opacity(0.06), Color.clear],
                        startPoint: .top, endPoint: .bottom
                    )
                }
            }
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.55)
            }
        }
    }
}

// MARK: - Glass Pill Button

/// 44×44 circular glass button, used for nav back/more buttons.
struct GlassPillButton: View {
    let isDark: Bool
    let action: () -> Void
    let icon: () -> AnyView

    var body: some View {
        Button(action: action) {
            icon()
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.05))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    Color.white.opacity(isDark ? 0.15 : 0.4),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: Color.black.opacity(isDark ? 0.2 : 0.06), radius: 4, y: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Glass Segmented Control

/// The selector owns its animation. Changing a filter must not animate the
/// wallet's entire outgoing/incoming content through the binding transaction.
struct GlassSegmentedControl: View {
    let items: [String]
    @Binding var selectedIndex: Int
    let isDark: Bool
    @Namespace private var selectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { i in
                let isSelected = selectedIndex == i
                Button {
                    guard !isSelected else { return }
                    selectedIndex = i
                } label: {
                    Text(LocalizedStringKey(items[i]))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.72))
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(isDark ? Color.white.opacity(0.22) : Color.white)
                                    .shadow(color: .black.opacity(isDark ? 0.12 : 0.09), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: selectionNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("segment.\(items[i])")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            Capsule()
                .fill(isDark ? Color.white.opacity(0.09) : Color(uiColor: .tertiarySystemFill))
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selectedIndex)
    }
}

// MARK: - Type Badge

/// Small pill badge showing ticket type + emoji.
struct TicketTypeBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let type: TicketType

    var body: some View {
        HStack(spacing: 4) {
            Text(type.emoji)
                .font(.system(size: 12))
            Text(type.displayName)
                .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(type.theme.accent.opacity(0.13))
        .overlay(
            Capsule()
                .strokeBorder(type.theme.accent.opacity(0.34), lineWidth: 1)
        )
        .foregroundStyle(colorScheme == .dark ? type.theme.accent : Color.primary)
        .clipShape(Capsule())
    }
}
