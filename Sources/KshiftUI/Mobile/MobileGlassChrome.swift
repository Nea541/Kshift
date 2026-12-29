import SwiftUI

/// Shared Liquid Glass capsule for mobile navigation bars and command toolbars.
/// Content stays on grouped surfaces; only navigation and command chrome uses
/// this native material, with a solid high-contrast fallback for Reduce
/// Transparency.
struct MobileGlassCapsule<Content: View>: View {
    private let minHeight: CGFloat
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat
    private let fillsWidth: Bool
    private let interactive: Bool
    private let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        minHeight: CGFloat = 52,
        horizontalPadding: CGFloat = 4,
        verticalPadding: CGFloat = 0,
        fillsWidth: Bool = true,
        interactive: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.minHeight = minHeight
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.fillsWidth = fillsWidth
        self.interactive = interactive
        self.content = content()
    }

    var body: some View {
        Group {
            if reduceTransparency {
                solidSurface
            } else {
                glassSurface
            }
        }
    }

    private var paddedContent: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
    }

    @ViewBuilder
    private var sizedContent: some View {
        if fillsWidth {
            paddedContent
                .frame(maxWidth: .infinity, minHeight: minHeight)
        } else {
            paddedContent
                .frame(minHeight: minHeight)
        }
    }

    private var solidSurface: some View {
        sizedContent
            .background(Capsule(style: .continuous).fill(.background))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(colorSchemeContrast == .increased ? 1 : 0.18),
                        lineWidth: colorSchemeContrast == .increased ? 1.5 : 0.6
                    )
            }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }

    private var glassSurface: some View {
        GlassEffectContainer(spacing: 0) {
            sizedContent
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: Capsule(style: .continuous)
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(colorScheme == .dark ? 0.16 : 0.48),
                            lineWidth: 0.6
                        )
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.34 : 0.14),
                    radius: 14,
                    y: 7
                )
        }
    }
}

/// A compact floating action cluster for navigation-bar controls. It hugs its
/// content so navigation titles remain unboxed and visually separate.
struct MobileGlassActionGroup<Content: View>: View {
    private let minHeight: CGFloat
    private let horizontalPadding: CGFloat
    private let content: Content

    init(
        minHeight: CGFloat = 44,
        horizontalPadding: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.minHeight = minHeight
        self.horizontalPadding = horizontalPadding
        self.content = content()
    }

    var body: some View {
        MobileGlassCapsule(
            minHeight: minHeight,
            horizontalPadding: horizontalPadding,
            fillsWidth: false
        ) {
            HStack(spacing: 0) {
                content
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A floating command toolbar used inside a mobile page, inset from the
/// viewport edges so it reads as a separate Liquid Glass layer.
struct MobileGlassToolbar<Content: View>: View {
    private let identifier: String
    private let content: Content

    init(identifier: String, @ViewBuilder content: () -> Content) {
        self.identifier = identifier
        self.content = content()
    }

    var body: some View {
        MobileGlassCapsule(minHeight: 52, horizontalPadding: 2) {
            content
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}
