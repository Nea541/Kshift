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
    }

    private var glassSurface: some View {
        GlassEffectContainer(spacing: 0) {
            sizedContent
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: Capsule(style: .continuous)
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
