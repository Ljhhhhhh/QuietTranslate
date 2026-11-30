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

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
