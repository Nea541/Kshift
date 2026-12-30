import SwiftUI

// Keep the window's planner commands from replacing a covered draft.
public extension FocusedValues {
    @Entry var kshiftMobilePanelPresented: Bool?
    @Entry var kshiftMobileEditorPresented: Bool?
}

// An AppKit sheet is sized independently of its parent. In a phone-sized Mac
// window, render the same SwiftUI content in the window's own coordinate space.
extension EnvironmentValues {
    @Entry var usesMobileWindow = false
    @Entry var mobilePageCovered = false
    @Entry fileprivate var closeMobilePage: MobileDismiss.Action?
    @Entry fileprivate var closeMobileMenu: MobileDismiss.Action?
}

@propertyWrapper
struct MobileDismiss: DynamicProperty {
    @Environment(\.dismiss) private var system
    @Environment(\.closeMobilePage) private var close

    struct Action {
        let perform: () -> Void
        func callAsFunction() { perform() }
    }

    @MainActor var wrappedValue: Action {
        close ?? Action { system() }
    }
}

private struct MobileLayer {
    enum Placement { case page, bottom, alert }
    let id: UUID
    let placement: Placement
    let close: () -> Void
    let view: AnyView
}

private enum MobileLayerKey: PreferenceKey {
    static var defaultValue: MobileLayer? { nil }
    static func reduce(value: inout MobileLayer?, nextValue: () -> MobileLayer?) {
        if let next = nextValue() { value = next }
    }
}

/// Each level consumes the nearest request, including requests from a List row.
/// The presenting view stays mounted so that scroll position and drafts survive.
private struct MobileLayerHost<Content: View>: View {
    let content: Content
    var depth = 0
    @State private var covered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            // Disabling the whole view would resign the composer's first responder,
            // removing its focused toolbar and the very menu being presented.
            .environment(\.mobilePageCovered, covered)
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            .overlayPreferenceValue(MobileLayerKey.self) { layer in
                // Menu → sheet can replace the presented view without a gap.
                // Observe presence on a stable ancestor, not individual layer lifetimes.
                ZStack {
                    if let layer {
                        GeometryReader { proxy in
                            ZStack(alignment: layer.placement == .alert ? .center : .bottom) {
                                Color.black.opacity(0.28)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if layer.placement == .bottom { layer.close() }
                                    }
                                    .accessibilityHidden(true)
                                // Type erasure at the presentation boundary permits nested pages.
                                AnyView(MobileLayerHost<AnyView>(content: layer.view, depth: depth + 1))
                                    .environment(\.closeMobilePage, MobileDismiss.Action(perform: layer.close))
                                    .frame(width: layer.placement == .alert ? min(320, max(1, proxy.size.width - 32)) : proxy.size.width)
                                    .frame(height: layer.placement == .page ? max(1, proxy.size.height - (depth == 0 ? 12 : 0)) : nil)
                                    .background(.background)
                                    .clipShape(UnevenRoundedRectangle(
                                        topLeadingRadius: 20,
                                        bottomLeadingRadius: layer.placement == .alert ? 20 : 0,
                                        bottomTrailingRadius: layer.placement == .alert ? 20 : 0,
                                        topTrailingRadius: 20
                                    ))
                                    .padding(.top, layer.placement == .alert || depth > 0 ? 0 : 12)
                                    .accessibilityElement(children: .contain)
                                    .accessibilityAddTraits(.isModal)
                                    .accessibilityIdentifier(depth == 0 ? "mobile-presentation-\(layer.placement)" : "mobile-presentation-\(layer.placement)-\(depth)")
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .id(layer.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                        }
                    }
                }
                .onChange(of: layer != nil, initial: true) { _, visible in
                    covered = visible
                }
            }
            .transformPreference(MobileLayerKey.self) { $0 = nil }
            .focusedSceneValue(\.kshiftMobilePanelPresented, covered || depth > 0)
    }
}

private struct MobileLayerSource<Layer: View>: ViewModifier {
    let isPresented: Bool
    let placement: MobileLayer.Placement
    let close: () -> Void
    let onDismiss: (() -> Void)?
    @ViewBuilder var layer: () -> Layer
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .transformPreference(MobileLayerKey.self) { request in
                if isPresented {
                    request = MobileLayer(id: id, placement: placement, close: close, view: AnyView(layer()))
                }
            }
            .onChange(of: isPresented) { wasOpen, isOpen in
                if wasOpen && !isOpen { onDismiss?() }
            }
    }
}

extension View {
    @ViewBuilder
    func mobileWindowHost(enabled: Bool) -> some View {
        if enabled {
            MobileLayerHost(content: self)
                .environment(\.usesMobileWindow, true)
                .clipped()
        } else {
            self
        }
    }

    fileprivate func mobileLayer<Layer: View>(
        _ placement: MobileLayer.Placement, isPresented: Bool, close: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Layer
    ) -> some View {
        modifier(MobileLayerSource(
            isPresented: isPresented, placement: placement, close: close, onDismiss: onDismiss, layer: content
        ))
    }

    func mobileSheet<Sheet: View>(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        MobileAdaptivePresentation(source: self) { source, inside in
            if inside {
                source.mobileLayer(.page, isPresented: isPresented.wrappedValue, close: {
                    isPresented.wrappedValue = false
                }, onDismiss: onDismiss, content: content)
            } else {
                source.sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
            }
        }
    }

    func mobileSheet<Item: Identifiable, Sheet: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Sheet
    ) -> some View {
        MobileAdaptivePresentation(source: self) { source, inside in
            if inside {
                let value = item.wrappedValue
                source.mobileLayer(.page, isPresented: value != nil, close: {
                    item.wrappedValue = nil
                }, onDismiss: onDismiss) {
                    if let value { content(value).id(value.id) }
                }
            } else {
                source.sheet(item: item, onDismiss: onDismiss, content: content)
            }
        }
    }

    func mobilePopover<Popover: View>(
        isPresented: Binding<Bool>, title: String? = nil,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> Popover
    ) -> some View {
        MobileAdaptivePresentation(source: self) { source, inside in
            if inside {
                source.mobileLayer(.bottom, isPresented: isPresented.wrappedValue, close: {
                    isPresented.wrappedValue = false
                }) {
                    if let title {
                        MobileSelectionPanel(title: title, close: { isPresented.wrappedValue = false }, content: content)
                    } else {
                        content()
                    }
                }
            } else {
                source.popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor,
                               arrowEdge: arrowEdge, content: content)
            }
        }
    }
}

private struct MobileAdaptivePresentation<Source: View, Body: View>: View {
    let source: Source
    @Environment(\.usesMobileWindow) private var inside
    @ViewBuilder var makeBody: (Source, Bool) -> Body
    var body: some View { makeBody(source, inside) }
}

private struct MobileSelectionPanel<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            MobileUtilityBar(title: title, trailing: MobileBarAction(
                title: "关闭", identifier: "mobile-menu-close", perform: close
            ))
            Divider()
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Put dismissal in the action itself: keyboard and accessibility activation
/// invoke the button directly rather than the pointer's button style.
struct MobileActionButton<Content: View>: View {
    @Environment(\.closeMobileMenu) private var finish
    private let role: ButtonRole?
    private let action: () -> Void
    private let label: Content

    init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Content) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(role: role) {
            action()
            finish?()
        } label: {
            label
        }
    }
}

extension MobileActionButton where Content == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

extension MobileActionButton where Content == Label<Text, Image> {
    init(_ title: String, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
    }
}

private struct MobileActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

private struct MobileOptionStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        MobileActionButton {
            configuration.isOn.toggle()
        } label: {
            HStack {
                configuration.label
                Spacer()
                if configuration.isOn { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

struct MobileMenu<Options: View, Trigger: View>: View {
    private let title: String
    private let options: Options
    private let trigger: Trigger
    @State private var open = false
    @Environment(\.usesMobileWindow) private var inside
    @Environment(\.closeMobileMenu) private var closeParent

    init(_ title: String, @ViewBuilder content: () -> Options, @ViewBuilder label: () -> Trigger) {
        self.title = title
        options = content()
        trigger = label()
    }

    var body: some View {
        if inside {
            Button { open = true } label: {
                if closeParent == nil {
                    trigger
                } else {
                    HStack {
                        trigger
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .mobileLayer(.bottom, isPresented: open, close: { open = false }) {
                MobileSelectionPanel(title: title, close: { open = false }) {
                    VStack(alignment: .leading, spacing: 0) { options }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .toggleStyle(MobileOptionStyle())
                        .buttonStyle(MobileActionStyle())
                        .environment(\.closeMobileMenu, MobileDismiss.Action(perform: finish))
                }
            }
        } else {
            Menu { options } label: { trigger }
        }
    }

    private func finish() {
        open = false
        closeParent?()
    }
}

extension MobileMenu where Trigger == Label<Text, Image> {
    init(_ title: String, systemImage: String, @ViewBuilder content: () -> Options) {
        self.init(title, content: content) { Label(title, systemImage: systemImage) }
    }
}

/// Reuse the picker's actual localized, tagged choices for its button and list.
struct MobilePicker<Selection: Hashable, Choices: View>: View {
    private let title: String
    @Binding private var selection: Selection
    private let choices: Choices
    @Environment(\.usesMobileWindow) private var inside
    @Environment(\.closeMobileMenu) private var closeMenu
    private let hideLabel: Bool

    init(_ title: String, selection: Binding<Selection>, hideLabel: Bool = false, @ViewBuilder content: () -> Choices) {
        self.hideLabel = hideLabel
        self.title = title
        _selection = selection
        choices = content()
    }

    var body: some View {
        if inside {
            if closeMenu != nil {
                optionRows
            } else {
                MobileMenu(title) { optionRows } label: {
                    HStack(spacing: 8) {
                        if !hideLabel {
                            Text(title)
                            Spacer(minLength: 4)
                        }
                        Group(subviews: choices) { rows in
                            if let current = rows.first(where: { $0.containerValues.tag(for: Selection.self) == selection }) {
                                current.foregroundStyle(.secondary)
                            }
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Picker(title, selection: $selection) { choices }
        }
    }

    private var optionRows: some View {
        ForEach(subviews: choices) { option in
            if let tag = option.containerValues.tag(for: Selection.self) {
                MobileActionButton { selection = tag } label: {
                    HStack {
                        option
                        Spacer()
                        if tag == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
                .accessibilityAddTraits(tag == selection ? .isSelected : [])
            }
        }
    }
}

private struct MobilePrompt<Actions: View, Message: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var actions: Actions
    @ViewBuilder var message: Message

    var body: some View {
        ViewThatFits(in: .vertical) {
            prompt.fixedSize(horizontal: false, vertical: true)
            ScrollView { prompt }
        }
    }

    private var prompt: some View {
        VStack(spacing: 10) {
            Text(title).font(.headline)
            message.font(.subheadline)
            Divider()
            VStack(spacing: 2) { actions }
                .buttonStyle(MobileActionStyle())
                .environment(\.closeMobileMenu, MobileDismiss.Action(perform: close))
        }
        .padding(20)
        .frame(maxWidth: .infinity)
    }
}

extension View {
    func mobileAlert<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder message: @escaping () -> Message = { EmptyView() }
    ) -> some View {
        mobileAlert(title, isPresented: isPresented, presenting: true, actions: { _ in actions() }, message: { _ in message() })
    }

    func mobileAlert<Value, Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Actions, @ViewBuilder message: @escaping (Value) -> Message
    ) -> some View {
        MobileAdaptivePresentation(source: self) { source, inside in
            if inside {
                source.mobileLayer(.alert, isPresented: isPresented.wrappedValue && data != nil, close: {
                    isPresented.wrappedValue = false
                }) {
                    if let data {
                        MobilePrompt(title: title, close: { isPresented.wrappedValue = false }) {
                            actions(data)
                        } message: { message(data) }
                    }
                }
            } else {
                source.alert(title, isPresented: isPresented, presenting: data, actions: actions, message: message)
            }
        }
    }

    func mobileConfirmationDialog<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
        @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder message: @escaping () -> Message = { EmptyView() }
    ) -> some View {
        MobileAdaptivePresentation(source: self) { source, inside in
            if inside {
                source.mobileLayer(.alert, isPresented: isPresented.wrappedValue, close: {
                    isPresented.wrappedValue = false
                }) {
                    MobilePrompt(title: title, close: { isPresented.wrappedValue = false }, actions: actions, message: message)
                }
            } else {
                source.confirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility,
                                          actions: actions, message: message)
            }
        }
    }
}

private struct MobileContextActions<Actions: View>: ViewModifier {
    @Environment(\.usesMobileWindow) private var inside
    @State private var open = false
    @ViewBuilder var actions: () -> Actions

    func body(content: Content) -> some View {
        if inside {
            content
                .simultaneousGesture(LongPressGesture().onEnded { _ in open = true })
                .accessibilityAction(named: "更多操作") { open = true }
                .mobileLayer(.bottom, isPresented: open, close: { open = false }) {
                    MobileSelectionPanel(title: "更多操作", close: { open = false }) {
                        VStack(alignment: .leading, spacing: 0) { actions() }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 6)
                            .buttonStyle(MobileActionStyle())
                            .environment(\.closeMobileMenu, MobileDismiss.Action { open = false })
                    }
                }
        } else {
            content.contextMenu(menuItems: actions)
        }
    }
}

extension View {
    func mobileContextMenu<Actions: View>(@ViewBuilder actions: @escaping () -> Actions) -> some View {
        modifier(MobileContextActions(actions: actions))
    }
}
