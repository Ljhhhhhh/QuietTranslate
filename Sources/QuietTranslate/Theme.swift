import AppKit
import SwiftUI

enum Celadon {
    static let accent = adaptive(0x0A5C5E, 0x2FB7B3)
    static let surface = adaptive(0xFBFAF6, 0x1E2423)
    static let surfaceTint = adaptive(0xFBFAF6, 0x1E2423, lightAlpha: 0.82, darkAlpha: 0.76)
    static let sidebar = adaptive(0xF0F0E9, 0x181E1D)
    static let field = adaptive(0xFFFFFF, 0x262D2B)
    static let ink = adaptive(0x1F2A26, 0xE6ECE9)
    static let muted = adaptive(0x5F6C67, 0x9AA9A4)
    static let edge = adaptive(0x1F2A26, 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.12)
    static let strip = adaptive(0x0A5C5E, 0x2FB7B3, lightAlpha: 0.09, darkAlpha: 0.14)
    static let warning = adaptive(0x8F4516, 0xE8A96B)
    static let innerHighlight = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.65, darkAlpha: 0.10)
    static let hairline = adaptive(0x1F2A26, 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.08)
    static let onAccent = adaptive(0xFFFFFF, 0x0D1A19)

    // 设置页「通透青瓷 + 无框凹陷青雾槽」语义色阶（高清晰浅瓷 / 深松烟玉）
    static let settingsCanvas = adaptive(0xFBFDFC, 0x1A201F)
    static let settingsSidebar = adaptive(0xF1F4F3, 0x151A19)
    static let settingsCard = adaptive(0xF2F6F5, 0x212A28)
    static let settingsCardEdge = adaptive(0x0A5C5E, 0xFFFFFF, lightAlpha: 0.12, darkAlpha: 0.10)
    static let settingsHairline = adaptive(0x0A5C5E, 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.08)
    static let settingsSelected = adaptive(0xE2F0EC, 0x2FB7B3, lightAlpha: 1, darkAlpha: 0.18)
    static let settingsWell = adaptive(0xE6F0EC, 0x151C1B)
    static let settingsWellHover = adaptive(0xDDEAE5, 0x192221)
    static let settingsWellFocused = adaptive(0xFFFFFF, 0x111716)
    static let settingsFooter = adaptive(0xF6FAF9, 0x171D1C)
    static let settingsInk = adaptive(0x14221F, 0xEDF3F1)
    static let settingsMuted = adaptive(0x556862, 0x93A6A0)
    static let settingsControlTop = adaptive(0xFFFFFF, 0x303B38)
    static let settingsControlBottom = adaptive(0xF5F8F7, 0x283230)
    static let settingsControlHover = adaptive(0xEEF5F3, 0x35423F)
    static let settingsControlEdge = adaptive(0x14221F, 0xFFFFFF, lightAlpha: 0.15, darkAlpha: 0.14)
    static let settingsHighlight = adaptive(0xFFFFFF, 0xFFFFFF, lightAlpha: 0.85, darkAlpha: 0.09)
    static let accentTop = adaptive(0x0E6E70, 0x36C4C0)
    static let accentBottom = adaptive(0x085052, 0x26A6A2)
    static let accentRim = adaptive(0x063F41, 0xFFFFFF, lightAlpha: 0.34, darkAlpha: 0.18)
    static let settingsDisabledBg = adaptive(0xEDF2F0, 0x232B29)
    static let danger = adaptive(0xC03E33, 0xEC776C)

    private static func adaptive(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1,
                                 darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension AppearanceMode {
    /// nil 表示跟随系统。
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

private struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension View {
    func celadonPanel(radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // 面板内按钮用自己的悬停与选中反馈；系统的键盘焦点蓝框会盖住图标，始终关闭。
        return buttonStyle(PanelButtonStyle()).tint(Celadon.accent).foregroundStyle(Celadon.ink)
            .focusEffectDisabled()
            .background(Celadon.surfaceTint.background(PanelMaterial()))
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(Celadon.edge, lineWidth: 0.5)
                    .overlay { shape.inset(by: 0.5).strokeBorder(Celadon.innerHighlight, lineWidth: 0.5) }
                    .allowsHitTesting(false)
            }
    }
}

/// 0.5pt 发丝线；系统 Divider 在浅色毛玻璃上过重。
struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(Celadon.hairline)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
            .accessibilityHidden(true)
    }
}

/// 面板内按钮：非激活浮层里系统按钮会显示为灰色，这里固定使用青瓷配色。
struct PanelPillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .medium : .regular))
            .foregroundStyle(prominent ? Celadon.onAccent : Celadon.ink)
            .padding(.horizontal, 11).padding(.vertical, 4)
            .background(prominent ? Celadon.accent : Celadon.field, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if !prominent { RoundedRectangle(cornerRadius: 6).strokeBorder(Celadon.edge, lineWidth: 0.5) }
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .modifier(PointerCursor())
    }
}

struct PointerCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                isHovered = true
                (isEnabled ? NSCursor.pointingHand : NSCursor.arrow).set()
            case .ended:
                isHovered = false
                NSCursor.arrow.set()
            }
        }
        .onChange(of: isEnabled) { _, enabled in
            if isHovered { (enabled ? NSCursor.pointingHand : NSCursor.arrow).set() }
        }
    }
}

struct PanelControlFeedback: ViewModifier {
    var isPressed = false
    var disabledOpacity: Double = 0.4
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(PointerCursor())
            .background(Celadon.accent.opacity(isEnabled ? (isPressed ? 0.24 : (isHovered ? 0.12 : 0)) : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
            .onHover { isHovered = $0 }
    }
}

struct PanelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .modifier(PanelControlFeedback(isPressed: configuration.isPressed))
    }
}

enum CeladonButtonKind: Equatable {
    case primary
    case secondary(active: Bool = false)
    case destructive
}

/// 统一封装的青瓷按钮样式：提供分层微渐变、顶缘高光、精细描边与克制投影，禁用态保持通透且切回箭头光标。
struct CeladonButtonStyle: ButtonStyle {
    var kind: CeladonButtonKind = .secondary()
    var compact = false
    var minWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        CeladonButtonSurface(
            label: configuration.label,
            kind: kind,
            compact: compact,
            minWidth: minWidth,
            isPressed: configuration.isPressed
        )
    }
}

private struct CeladonButtonSurface<Label: View>: View {
    let label: Label
    let kind: CeladonButtonKind
    let compact: Bool
    let minWidth: CGFloat?
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var height: CGFloat { compact ? 25 : 28 }
    private var radius: CGFloat { compact ? 6 : 7 }
    private var horizontalPadding: CGFloat {
        switch kind {
        case .primary: compact ? 12 : 16
        case .secondary: compact ? 10 : 12
        case .destructive: 8
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        label
            .font(.system(size: compact ? 12 : 12.5, weight: labelWeight))
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height)
            .background { backgroundView(shape: shape) }
            .overlay { borderOverlay(shape: shape) }
            .shadow(color: shadowColor, radius: shadowRadius, y: shadowY)
            .scaleEffect(isEnabled && isPressed ? 0.985 : 1)
            .opacity(isEnabled && isPressed ? 0.88 : 1)
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
            .onHover { isHovered = $0 }
            .modifier(PointerCursor())
    }

    private var labelWeight: Font.Weight {
        switch kind {
        case .primary, .destructive: .medium
        case .secondary(let active): active ? .medium : .regular
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary:
            isEnabled ? Celadon.onAccent : Celadon.settingsMuted.opacity(0.62)
        case .secondary(let active):
            if active { Celadon.accent }
            else { isEnabled ? Celadon.settingsInk : Celadon.settingsMuted.opacity(0.55) }
        case .destructive:
            isEnabled ? Celadon.danger : Celadon.settingsMuted.opacity(0.42)
        }
    }

    @ViewBuilder
    private func backgroundView(shape: RoundedRectangle) -> some View {
        switch kind {
        case .primary:
            if isEnabled {
                shape.fill(
                    LinearGradient(colors: [Celadon.accentTop, Celadon.accentBottom],
                                   startPoint: .top, endPoint: .bottom)
                )
                .overlay {
                    if isHovered { shape.fill(Color.white.opacity(0.08)) }
                }
            } else {
                shape.fill(Celadon.settingsDisabledBg)
            }
        case .secondary(let active):
            if active {
                shape.fill(Celadon.settingsSelected)
            } else if isEnabled {
                shape.fill(
                    LinearGradient(
                        colors: isHovered
                            ? [Celadon.settingsControlHover, Celadon.settingsControlHover]
                            : [Celadon.settingsControlTop, Celadon.settingsControlBottom],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            } else {
                shape.fill(Celadon.settingsDisabledBg.opacity(0.8))
            }
        case .destructive:
            shape.fill(isEnabled && isHovered ? Celadon.danger.opacity(0.09) : .clear)
        }
    }

    @ViewBuilder
    private func borderOverlay(shape: RoundedRectangle) -> some View {
        switch kind {
        case .primary:
            if isEnabled {
                shape.strokeBorder(Celadon.accentRim, lineWidth: 0.5)
                    .overlay {
                        shape.inset(by: 0.5)
                            .strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.24), .clear],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.5
                            )
                    }
                    .allowsHitTesting(false)
            } else {
                shape.strokeBorder(Celadon.settingsCardEdge, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        case .secondary(let active):
            let strokeColor: Color = active
                ? Celadon.accent.opacity(0.45)
                : (isEnabled && isHovered ? Celadon.accent.opacity(0.32) : Celadon.settingsControlEdge)
            shape.strokeBorder(strokeColor, lineWidth: active ? 1 : 0.5)
                .overlay {
                    if isEnabled && !active {
                        shape.inset(by: 0.5)
                            .strokeBorder(
                                LinearGradient(colors: [Celadon.settingsHighlight, .clear],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.5
                            )
                    }
                }
                .allowsHitTesting(false)
        case .destructive:
            if isEnabled && isHovered {
                shape.strokeBorder(Celadon.danger.opacity(0.24), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private var shadowColor: Color {
        guard isEnabled else { return .clear }
        switch kind {
        case .primary: return Celadon.accent.opacity(isHovered ? 0.28 : 0.20)
        case .secondary(let active): return active ? .clear : Color.black.opacity(0.06)
        case .destructive: return .clear
        }
    }

    private var shadowRadius: CGFloat {
        switch kind {
        case .primary: isHovered ? 3.5 : 2.5
        case .secondary: 1.5
        case .destructive: 0
        }
    }

    private var shadowY: CGFloat {
        switch kind {
        case .primary: 1.2
        case .secondary: 0.8
        case .destructive: 0
        }
    }
}

/// 统一封装的青瓷按钮组件，供设置页各操作入口共用。
struct CeladonButton: View {
    let title: String
    var systemImage: String? = nil
    var kind: CeladonButtonKind = .secondary()
    var compact = false
    var minWidth: CGFloat? = nil
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                }
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(CeladonButtonStyle(kind: kind, compact: compact, minWidth: minWidth))
    }
}

struct CeladonMenuEntry {
    let title: String
    var checked = false
    var children: [CeladonMenuEntry] = []
    var action: (() -> Void)? = nil
}

/// 统一封装的下拉菜单按钮：外观与 CeladonButton 完全一致，点击弹出原生 macOS NSMenu。
struct CeladonMenuButton: View {
    let title: String
    var leadingIcon: String? = nil
    var compact = false
    let entries: () -> [CeladonMenuEntry]
    @State private var anchor: MenuAnchorView?

    var body: some View {
        Button {
            anchor?.present(entries: entries())
        } label: {
            HStack(spacing: 5) {
                if let leadingIcon {
                    Image(systemName: leadingIcon)
                        .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                }
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Celadon.settingsMuted)
            }
        }
        .buttonStyle(CeladonButtonStyle(kind: .secondary(), compact: compact))
        .background(MenuAnchorRepresentable { anchor = $0 })
    }
}

private struct MenuAnchorRepresentable: NSViewRepresentable {
    let onResolve: (MenuAnchorView) -> Void
    func makeNSView(context: Context) -> MenuAnchorView {
        let view = MenuAnchorView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }
    func updateNSView(_ view: MenuAnchorView, context: Context) {}
}

private final class MenuAnchorView: NSView {
    private var handlers: [MenuActionHandler] = []
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func present(entries: [CeladonMenuEntry]) {
        handlers.removeAll()
        let menu = buildMenu(entries: entries)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }

    private func buildMenu(entries: [CeladonMenuEntry]) -> NSMenu {
        let menu = NSMenu(title: "")
        for entry in entries {
            let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            item.state = entry.checked ? .on : .off
            if !entry.children.isEmpty {
                item.submenu = buildMenu(entries: entry.children)
            } else if let action = entry.action {
                let handler = MenuActionHandler(action: action)
                handlers.append(handler)
                item.target = handler
                item.action = #selector(MenuActionHandler.invoke)
            }
            menu.addItem(item)
        }
        return menu
    }
}

private final class MenuActionHandler: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
