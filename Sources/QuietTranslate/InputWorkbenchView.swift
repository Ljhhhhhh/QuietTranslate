import SwiftUI

/// 输入翻译「砚」：译文是主角，原文退到次要位置，控件在鼠标移入时才出现。
struct InputWorkbenchView: View {
    @ObservedObject var m: TranslationModel
    let close: () -> Void
    let openSettings: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var sourceHeight: CGFloat = 26
    @State private var outputHeight: CGFloat = 28
    @State private var sourceExpanded = false
    @State private var reportedHeight: CGFloat = 0

    private static let horizontalPadding: CGFloat = 28
    private static let serif = Font.Design.serif

    private var canTranslate: Bool {
        !m.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && m.source.count <= Settings.maxInput
    }
    private var result: TranslationResult? { m.selectedResult }
    private var isDone: Bool { result?.phase == .done && !(result?.output.isEmpty ?? true) }
    private var isLoading: Bool { result?.phase == .loading }
    private var hasOutputState: Bool {
        guard let result else { return false }
        return !result.output.isEmpty || result.phase != .idle
    }
    private var showsActions: Bool { hovered }

    // 上 26 + 原文 + 短线(16 + 1.5 + 14) + 译文 + 底栏(18 + 26) + 下 16
    private var desiredHeight: CGFloat {
        m.configurationError != nil ? 150 : 117.5 + sourceHeight + outputHeight
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = m.configurationError {
                WarningText(message: error)
                Button("打开设置", action: openSettings)
                    .buttonStyle(PanelPillButtonStyle(prominent: true)).padding(.top, 10)
                Spacer(minLength: 0)
            } else {
                sourceSection
                Capsule().fill(Celadon.accent).frame(width: 20, height: 1.5)
                    .opacity(hasOutputState ? 1 : 0.35)
                    .padding(.top, 16).padding(.bottom, 14)
                    .accessibilityHidden(true)
                ReadingScroll {
                    outputContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { outputHeight = $0 }
                }
                .id(result?.id)
                meta
            }
        }
        .padding(.horizontal, Self.horizontalPadding).padding(.top, 26).padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            PanelIconButton(icon: "xmark", title: "关闭", hint: "关闭（Esc）", action: close)
                .padding(10).revealed(showsActions)
        }
        .background(WindowDragArea())
        .celadonPanel(radius: 18)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: showsActions)
        .onChange(of: desiredHeight, initial: true) { _, height in report(height) }
        .onChange(of: isLoading) { _, loading in
            if loading { reportedHeight = desiredHeight } else { report(desiredHeight) }
        }
        .onChange(of: isDone) { _, done in if !done { sourceExpanded = false } }
    }

    // MARK: 原文

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if m.source.count > Settings.maxInput {
                WarningText(message: "原文过长（上限 \(Settings.maxInput) 字）")
            }
            // 翻译完成后原文退为灰色小字；点进原文框即展开为完整原文，再次修改后译文失效、自动恢复。
            SourceEditor(text: $m.source, submit: submit, dimmed: isDone && !sourceExpanded,
                         maxHeight: isDone && !sourceExpanded ? 40 : 140,
                         onActivate: { if isDone { sourceExpanded = true } })
            if Phonetics.supports(m.source), result?.dictionaryMode != true {
                HStack(spacing: 4) {
                    PhoneticLine(phonetics: m.phonetics, phase: m.phoneticPhase, retry: m.retryPhonetics)
                        .foregroundStyle(Celadon.muted)
                    SpeechButton(player: m.speech, target: .source, text: m.source, language: "en-US")
                }
            }
        }
        .padding(.trailing, 24)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { sourceHeight = $0 }
    }

    // MARK: 译文

    @ViewBuilder private var outputContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let result {
                if result.dictionaryMode, !result.output.isEmpty || result.phase == .loading {
                    dictionary(result)
                } else if !result.output.isEmpty {
                    Text(result.output)
                        .font(.system(size: 22, design: Self.serif)).lineSpacing(7).tracking(0.2)
                        .textSelection(.enabled)
                    PhoneticLine(phonetics: m.outputPhonetics, phase: m.outputPhoneticPhase,
                                 retry: m.retryOutputPhonetics)
                        .foregroundStyle(Celadon.muted).padding(.top, 6)
                }
                if result.phase == .loading { Skeleton().padding(.top, result.output.isEmpty ? 0 : 10) }
                if case .failed(let message) = result.phase {
                    WarningText(message: message)
                    Button("重试") { m.retry(result.id) }
                        .buttonStyle(PanelPillButtonStyle(prominent: true)).padding(.top, 8)
                } else if result.phase == .idle, result.hasRequested {
                    Button("重新翻译") { m.retry(result.id) }
                        .buttonStyle(PanelPillButtonStyle()).padding(.top, 4)
                }
                if !hasOutputState {
                    Text("译文会出现在这里")
                        .font(.system(size: 18, design: Self.serif)).foregroundStyle(Celadon.muted).opacity(0.45)
                }
            }
            SpeechFeedback(player: m.speech).padding(.top, 8)
        }
    }

    private func dictionary(_ result: TranslationResult) -> some View {
        let lines = result.output.split(whereSeparator: \.isNewline).map(String.init)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(m.source.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 30, weight: .semibold, design: Self.serif)).textSelection(.enabled)
                PhoneticLine(phonetics: m.phonetics, phase: m.phoneticPhase, retry: m.retryPhonetics)
                    .foregroundStyle(Celadon.muted)
                SpeechButton(player: m.speech, target: .source, text: m.source, language: "en-US")
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in dictionaryLine(line) }
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private func dictionaryLine(_ line: String) -> some View {
        if let label = line.range(of: "^例句[：:]\\s*", options: .regularExpression) {
            Text(line[label.upperBound...])
                .font(.system(size: 15, design: Self.serif)).foregroundStyle(Celadon.muted).lineSpacing(5)
        } else if let label = line.range(of: "^[a-z]{1,6}\\. ", options: .regularExpression) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(line[label].dropLast())
                    .font(.system(size: 14, design: Self.serif)).italic().foregroundStyle(Celadon.accent)
                Text(line[label.upperBound...]).font(.system(size: 19, design: Self.serif)).lineSpacing(6)
            }
        } else {
            Text(line).font(.system(size: 19, design: Self.serif)).lineSpacing(6)
        }
    }

    // MARK: 底栏

    private var meta: some View {
        HStack(spacing: 6) {
            DirectionMenu(m: m, retranslate: { if canTranslate { m.translate(using: m.selectedEngineID) } })
            separator("·")
            ScrollView(.horizontal) { engines }.scrollIndicators(.hidden)
            actions
        }
        .font(.system(size: 11)).tracking(0.4)
        .frame(height: 26)
        .padding(.leading, -4)   // 方向文字的内边距抵消，使其与原文左缘光学对齐
        .padding(.top, 18)
    }

    private func separator(_ mark: String) -> some View {
        Text(mark).foregroundStyle(Celadon.muted).opacity(0.5).accessibilityHidden(true)
    }

    private var engines: some View {
        HStack(spacing: 6) {
            ForEach(Array(m.results.enumerated()), id: \.element.id) { index, item in
                if index > 0 { separator("/") }
                let selected = m.selectedEngineID == item.id
                Button { m.selectEngine(item.id) } label: {
                    HStack(spacing: 4) {
                        Text(item.configuration.name).lineLimit(1)
                        if item.phase == .loading {
                            ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10)
                        } else if case .failed = item.phase {
                            Image(systemName: "exclamationmark.circle").accessibilityLabel("翻译失败")
                        }
                    }
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected ? Celadon.ink : Celadon.muted)
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(PanelControlFeedback())
                .help(index < 9 ? "\(item.configuration.model)（⌘\(index + 1)）" : item.configuration.model)
                .accessibilityLabel(item.configuration.name + (index == 0 ? "，首选引擎" : ""))
                .accessibilityValue(selected ? "已选中" : "未选中")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if let feedback = m.copyFeedback {
                Text(feedback == .copied ? "已复制" : "复制失败")
                    .font(.system(size: 11.5)).tracking(0)
                    .foregroundStyle(feedback == .copied ? Celadon.surface : Celadon.warning)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(feedback == .copied ? Celadon.ink : Celadon.warning.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 6))
                    .padding(.trailing, 4)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Group {
                SpeechButton(player: m.speech, target: .translation, text: result?.output ?? "",
                             language: m.outputSpeechLanguage, available: result?.phase == .done)
                CopyButton(m: m)
            }
            .revealed(showsActions)
            PinButton(m: m).revealed(showsActions || m.isPinned)
        }
    }

    /// 译文流式到达时只增不减：占位条在结束时消失会让窗口先长后缩，造成抖动；结束后再一次回到真实高度。
    private func report(_ height: CGFloat) {
        let next = isLoading ? max(height, reportedHeight) : height
        reportedHeight = next
        heightChanged(next)
    }

    private func submit() {
        guard canTranslate else { return }
        m.translate(using: m.selectedEngineID)
    }
}

/// 翻译中的占位：两条青瓷淡色线轻微呼吸；减弱动态效果时保持静止。
private struct Skeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            bone(392)
            bone(240)
        }
        .opacity(dim ? 0.45 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityLabel("正在翻译")
    }

    private func bone(_ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6).fill(Celadon.strip).frame(width: width, height: 12)
    }
}
