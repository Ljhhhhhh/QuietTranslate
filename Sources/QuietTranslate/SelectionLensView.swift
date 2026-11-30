import SwiftUI

struct SelectionLensView: View {
    private enum Action { case pin, copy, close }
    @ObservedObject var m: TranslationModel
    let close: () -> Void
    let openInput: () -> Void
    let openSettings: () -> Void
    let openAccessibility: () -> Void
    let heightChanged: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var actionsHovered = false
    @FocusState private var focusedAction: Action?

    private var showsActions: Bool { actionsHovered || focusedAction != nil }

    private var isWord: Bool { Phonetics.supports(m.source) }
    private var isSelectionFailure: Bool {
        guard m.source.isEmpty, case .failed = m.selectedResult?.phase else { return false }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Hairline().opacity(isSelectionFailure ? 0 : 1)
            ReadingScroll {
                content
                    .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 14)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { heightChanged($0 + 33) }
            }
            .id(m.selectedEngineID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) { copyToast }
        .celadonPanel()
        .onHover { actionsHovered = $0 }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: showsActions)
    }

    // 复制反馈浮在角落，不改变透镜高度；图标隐藏时键盘复制也能看到结果。
    @ViewBuilder private var copyToast: some View {
        if let feedback = m.copyFeedback {
            Text(feedback == .copied ? "已复制" : "复制失败")
                .font(.system(size: 11.5))
                .foregroundStyle(feedback == .copied ? Celadon.surface : Celadon.warning)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(feedback == .copied ? Celadon.ink : Celadon.warning.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 6))
                .padding(10)
                .accessibilityAddTraits(.updatesFrequently)
                .allowsHitTesting(false)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            if isSelectionFailure { Spacer(minLength: 0) } else { EngineSwitcher(m: m) }
            HStack(spacing: 2) {
                // 钉住后钉住图标常显，其余操作在鼠标移入透镜时渐显。
                CopyButton(m: m).focusable(m.hasCopyableOutput).focused($focusedAction, equals: .copy)
                    .revealed(showsActions)
                PanelIconButton(icon: "xmark", title: "关闭", hint: "关闭（Esc）", action: close)
                    .focusable().focused($focusedAction, equals: .close)
                    .revealed(showsActions)
                PinButton(m: m).focusable().focused($focusedAction, equals: .pin)
                    .revealed(showsActions || m.isPinned)
            }
            .frame(height: 26)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(WindowDragArea())
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = m.configurationError {
                WarningText(message: error)
                Button("打开设置", action: openSettings).buttonStyle(PanelPillButtonStyle(prominent: true))
            } else if let result = m.selectedResult {
                if m.source.isEmpty, case .failed(let error) = result.phase {
                    WarningText(message: error)
                    HStack {
                        Spacer(minLength: 0)
                        Button("打开辅助功能设置", action: openAccessibility)
                            .buttonStyle(PanelPillButtonStyle())
                        Button("转到输入翻译", action: openInput)
                            .buttonStyle(PanelPillButtonStyle(prominent: true))
                    }
                } else {
                    sourceLine
                    if m.source.count > Settings.maxInput {
                        WarningText(message: "原文过长（上限 \(Settings.maxInput) 字）")
                        Button("转到输入翻译", action: openInput)
                            .buttonStyle(PanelPillButtonStyle(prominent: true))
                    } else {
                        ResultText(result: result, size: isWord ? 14.5 : 16)
                    }
                    PhoneticLine(phonetics: m.outputPhonetics, phase: m.outputPhoneticPhase,
                                 retry: m.retryOutputPhonetics)
                        .foregroundStyle(Celadon.muted)
                    if result.phase == .idle, result.hasRequested {
                        Button("重新翻译") { m.retry(result.id) }
                            .buttonStyle(.link).font(.system(size: 12)).modifier(PointerCursor())
                    } else if case .failed = result.phase {
                        HStack(spacing: 6) {
                            Spacer(minLength: 0)
                            Button("转到输入翻译", action: openInput).buttonStyle(PanelPillButtonStyle())
                            Button("重试") { m.retry(result.id) }.buttonStyle(PanelPillButtonStyle(prominent: true))
                        }
                    }
                }
            }
            SpeechFeedback(player: m.speech)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var sourceLine: some View {
        if isWord {
            let headword = Text(m.source).font(.system(size: 21, weight: .semibold)).textSelection(.enabled)
            if m.phonetics?.us != nil || m.phoneticPhase != .idle {
                headword
                HStack(spacing: 4) {
                    PhoneticLine(phonetics: m.phonetics, phase: m.phoneticPhase, retry: m.retryPhonetics)
                        .foregroundStyle(Celadon.muted)
                    SpeechButton(player: m.speech, target: .source, text: m.source, language: "en-US")
                }
            } else {
                // 没有音标（在线音标关闭等）时，朗读按钮直接贴在词头旁，不另占一行。
                HStack(spacing: 6) {
                    headword
                    SpeechButton(player: m.speech, target: .source, text: m.source, language: "en-US")
                }
            }
        } else {
            Text(m.source)
                .lineLimit(1).font(.system(size: 12)).foregroundStyle(Celadon.muted)
                .accessibilityLabel("原文，\(m.source)")
        }
    }
}

extension View {
    func revealed(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0).allowsHitTesting(visible)
    }
}
