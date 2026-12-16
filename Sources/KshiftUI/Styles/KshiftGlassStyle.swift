import SwiftUI

public struct KshiftGlassGroup<Content: View>: View {
  private let spacing: CGFloat
  private let content: Content

  public init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
    self.spacing = spacing
    self.content = content()
  }

  public var body: some View {
    GlassEffectContainer(spacing: spacing) {
      content
    }
  }
}

public enum KshiftToolbarGroupRole: String, Sendable {
  case navigation
  case display
  case utility
  case primary
}

public enum KshiftToolbarGroupSurface: Sendable {
  case glass
  case plain
}

private struct KshiftToolbarGroupRoleKey: EnvironmentKey {
  static let defaultValue: KshiftToolbarGroupRole? = nil
}

public extension EnvironmentValues {
  var kshiftToolbarGroupRole: KshiftToolbarGroupRole? {
    get { self[KshiftToolbarGroupRoleKey.self] }
    set { self[KshiftToolbarGroupRoleKey.self] = newValue }
  }
}

/// One semantic toolbar action cluster. Controls inside the cluster share a
/// single native Liquid Glass surface; separate clusters never merge.
public struct KshiftToolbarGroup<Content: View>: View {
  private let role: KshiftToolbarGroupRole
  private let surface: KshiftToolbarGroupSurface
  private let identifier: String
  private let namespace: Namespace.ID?
  private let content: Content

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast

  public init(
    role: KshiftToolbarGroupRole,
    surface: KshiftToolbarGroupSurface = .glass,
    identifier: String,
    namespace: Namespace.ID? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.role = role
    self.surface = surface
    self.identifier = identifier
    self.namespace = namespace
    self.content = content()
  }

  public var body: some View {
    Group {
      switch surface {
      case .glass:
        glassContent
          .modifier(KshiftOptionalGlassEffectID(id: identifier, namespace: namespace))
          .environment(\.kshiftToolbarGroupRole, role)
      case .plain:
        content
          .frame(minHeight: 44)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(identifier)
  }

  @ViewBuilder
  private var glassContent: some View {
    if reduceTransparency {
      content
        .padding(.horizontal, 2)
        .frame(minHeight: 44)
        .background(shape.fill(.background))
        .overlay {
          shape.strokeBorder(
            Color.primary.opacity(colorSchemeContrast == .increased ? 1 : 0.2),
            lineWidth: colorSchemeContrast == .increased ? 2 : 1
          )
        }
    } else {
      content
        .padding(.horizontal, 2)
        .frame(minHeight: 44)
        .glassEffect(glass, in: shape)
    }
  }

  private var shape: Capsule {
    Capsule(style: .continuous)
  }

  private var glass: Glass {
    switch role {
    case .primary:
      return .regular
        .tint(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.18))
        .interactive()
    case .navigation, .display, .utility:
      return .regular.interactive()
    }
  }
}

/// Shared native container for visually distinct semantic toolbar groups.
public struct KshiftToolbarGlassRow<Content: View>: View {
  private let groupSpacing: CGFloat
  private let content: Content

  public init(groupSpacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
    self.groupSpacing = groupSpacing
    self.content = content()
  }

  public var body: some View {
    GlassEffectContainer(spacing: groupSpacing) {
      HStack(spacing: groupSpacing) {
        content
      }
    }
  }
}

private struct KshiftOptionalGlassEffectID: ViewModifier {
  let id: String
  let namespace: Namespace.ID?

  @ViewBuilder
  func body(content: Content) -> some View {
    if let namespace {
      content.glassEffectID(id, in: namespace)
    } else {
      content
    }
  }
}

public struct KshiftInteractiveGlassCard<Content: View>: View {
  private let action: () -> Void
  private let content: Content

  public init(action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
    self.action = action
    self.content = content()
  }

  public var body: some View {
    Button(action: action) {
      content
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: shape)
        .overlay {
          shape.strokeBorder(borderColor, lineWidth: borderWidth)
        }
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .modifier(KshiftGlassSurfaceModifier(shape: shape))
  }

  @Environment(\.colorSchemeContrast) private var colorSchemeContrast

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: 20, style: .continuous)
  }

  private var borderColor: Color {
    colorSchemeContrast == .increased ? .primary : .primary.opacity(0.12)
  }

  private var borderWidth: CGFloat {
    colorSchemeContrast == .increased ? 2 : 1
  }
}

private struct KshiftGlassSurfaceModifier<S: Shape>: ViewModifier {
  let shape: S

  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  @ViewBuilder
  func body(content: Content) -> some View {
    if reduceTransparency {
      content
        .background(.regularMaterial, in: shape)
        .clipShape(shape)
    } else {
      content
        .glassEffect(.regular.interactive(), in: shape)
    }
  }
}

public struct KshiftPrimaryGlassButton<Label: View>: View {
  private let action: () -> Void
  private let label: Label

  public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
    self.action = action
    self.label = label()
  }

  public var body: some View {
    Button(action: action) {
      label
        .font(.headline.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: shape)
        .overlay {
          shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .modifier(KshiftGlassSurfaceModifier(shape: shape))
    .frame(minHeight: 44)
  }

  private var shape: Capsule {
    Capsule(style: .continuous)
  }
}

public struct KshiftSecondaryGlassButton<Label: View>: View {
  private let action: () -> Void
  private let label: Label

  public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
    self.action = action
    self.label = label()
  }

  public var body: some View {
    Button(action: action) {
      label
        .frame(minHeight: 28)
    }
    .buttonStyle(.glass)
    .controlSize(.large)
    .frame(minHeight: 44)
  }
}

public struct KshiftCompactGlassButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.kshiftToolbarGroupRole) private var groupRole

  public init() {}

  @ViewBuilder
  public func makeBody(configuration: Configuration) -> some View {
    if groupRole == nil {
      configuration.label
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .frame(minWidth: 36, minHeight: 34)
        .contentShape(shape)
        .glassEffect(.regular.interactive(), in: shape)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.45)
    } else {
      groupedBody(configuration: configuration)
    }
  }

  private func groupedBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(.primary)
      .frame(minWidth: 44, minHeight: 44)
      .background {
        if configuration.isPressed {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.08))
            .padding(.vertical, 5)
        }
      }
      .contentShape(Rectangle())
      .opacity(isEnabled ? 1 : 0.45)
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
  }
}

public struct KshiftCompactAccentGlassButtonStyle: ButtonStyle {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.kshiftToolbarGroupRole) private var groupRole

  public init() {}

  @ViewBuilder
  public func makeBody(configuration: Configuration) -> some View {
    if groupRole == nil {
      configuration.label
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 6)
        .frame(minWidth: 36, minHeight: 34)
        .contentShape(shape)
        .glassEffect(
          .regular.tint(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.18)).interactive(),
          in: shape
        )
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.45)
    } else {
      groupedBody(configuration: configuration)
    }
  }

  private func groupedBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(Color.accentColor)
      .frame(minWidth: 44, minHeight: 44)
      .background {
        if configuration.isPressed {
          Capsule(style: .continuous)
            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10))
            .padding(.vertical, 5)
        }
      }
      .contentShape(Rectangle())
      .opacity(isEnabled ? 1 : 0.45)
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
  }
}
