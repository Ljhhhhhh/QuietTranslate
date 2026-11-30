import AppKit
import SwiftUI

struct DirectionMenu: View {
    @ObservedObject var m: TranslationModel
    var retranslate: () -> Void = {}
    @State private var isPresented = false
    private var toEnglish: Bool { m.direction.target(for: m.source) == "English" }

    private func title(for direction: Direction) -> String {
        switch direction {
        case .auto: "自动 · 中英互译"
        case .toChinese: "英语 → 简体中文"
        case .toEnglish: "简体中文 → 英语"
        }
    }

    // 有原文时显示实际方向。
    private var label: String {
        if m.direction == .auto, m.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title(for: .auto)
        }
        return toEnglish ? "简体中文 → 英语" : "英语 → 简体中文"
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Text(label)
            .foregroundStyle(Celadon.muted)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PanelControlFeedback(isPressed: isPresented))
        .fixedSize()
        .accessibilityLabel("翻译方向")
        .accessibilityValue(title(for: m.direction))
        .help(toEnglish ? "当前译为英语" : "当前译为简体中文")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Direction.allCases) { direction in
                    row(title(for: direction), selected: m.direction == direction) {
                        guard m.direction != direction else { return }
                        m.direction = direction
                        retranslate()
                    }
                }
            }
            .font(.system(size: 13))
            .padding(6).frame(width: 232)
            .background(Celadon.surface)
            .onExitCommand { isPresented = false }
        }
    }

    private func row(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            isPresented = false
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(text)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Celadon.accent : Celadon.ink)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PanelControlFeedback())
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// NSTextView 先处理输入法组合；只有未组合的 Return 才提交。
private final class SourceTextView: NSTextView {
    var submit: () -> Void = {}
    var onActivate: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        onActivate()
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // 组合输入先于 SwiftUI 绑定更新，占位提示必须读取原生编辑状态。
        guard string.isEmpty, !hasMarkedText() else { return }
        ("输入或粘贴文字…" as NSString).draw(at: textContainerOrigin, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor(Celadon.muted).withAlphaComponent(0.75)
        ])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.initialFirstResponder = self
        // 首次显示时，SwiftUI 可能在窗口成为 key window 后才挂载编辑器。
        if window.isKeyWindow { window.makeFirstResponder(self) }
    }
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
        if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText(),
           modifiers.isEmpty {
            if !event.isARepeat { submit() }
        } else if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText(),
                  (modifiers == .shift || modifiers == .option) {
            insertNewline(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    var submit: () -> Void
    /// 翻译完成后原文退为次要色小字，并只露出前两行；再次输入会使译文失效，自动恢复。
    var dimmed = false
    var maxHeight: CGFloat = 140
    /// 用户点进原文框时调用；折叠态据此展开为完整的墨色原文。
    var onActivate: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let editor = SourceTextView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.insertionPointColor = NSColor(Celadon.accent)
        editor.textContainerInset = NSSize(width: 0, height: 0)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel("待翻译的原文")
        Self.style(editor, dimmed: dimmed)
        context.coordinator.dimmed = dimmed
        scroll.documentView = editor
        return scroll
    }

    static func style(_ editor: NSTextView, dimmed: Bool) {
        let font = NSFont.systemFont(ofSize: dimmed ? 14 : 16)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = dimmed ? 4 : 6
        let color = NSColor(dimmed ? Celadon.muted : Celadon.ink)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, .foregroundColor: color]
        editor.font = font
        editor.defaultParagraphStyle = paragraph
        editor.textColor = color
        editor.typingAttributes = attributes
        // 输入法组合中不改动已有文本属性，避免打断候选。
        if !editor.hasMarkedText(), let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
        // 折叠成两行时内容不会溢出，滚动条的残影不应出现；这里只隐藏，不改动布局。
        editor.enclosingScrollView?.verticalScroller?.alphaValue = dimmed ? 0 : 1
        editor.needsDisplay = true
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? SourceTextView else { return }
        editor.submit = submit
        editor.onActivate = onActivate
        if context.coordinator.dimmed != dimmed {
            context.coordinator.dimmed = dimmed
            Self.style(editor, dimmed: dimmed)
        }
        if editor.string != text, !editor.hasMarkedText() {
            editor.string = text
            editor.textStorage?.setAttributes(editor.typingAttributes,
                                               range: NSRange(location: 0, length: (text as NSString).length))
            editor.needsDisplay = true
        }
        // 折叠态只显示开头两行；窗口收缩后滚动位置可能停在文末，需在布局完成后回到顶部。
        if dimmed, !editor.hasMarkedText() {
            DispatchQueue.main.async { [weak scroll] in
                guard let scroll, scroll.contentView.bounds.origin.y != 0 else { return }
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0,
              let editor = scroll.documentView as? NSTextView,
              let container = editor.textContainer, let layout = editor.layoutManager else { return nil }
        // 外接鼠标时系统使用常驻滚动条，会占用约 17pt；测量宽度必须与实际排版宽度一致，否则换行位置不同、末尾被裁掉。
        let reserved = scroll.scrollerStyle == .legacy && scroll.hasVerticalScroller
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        container.containerSize = NSSize(width: width - reserved, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height + editor.textContainerInset.height * 2
        return CGSize(width: width, height: min(maxHeight, max(26, ceil(height))))
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SourceEditor
        var dimmed = false
        init(_ parent: SourceEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }
    }
}

struct EngineSwitcher: View {
    @ObservedObject var m: TranslationModel
    var showsShortcuts = false

    var body: some View {
        ScrollView(.horizontal) {
            segments
        }
        .scrollIndicators(.automatic)
        .frame(height: 26)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("翻译引擎")
    }

    private var segments: some View {
        HStack(spacing: 12) {
            ForEach(Array(m.results.enumerated()), id: \.element.id) { index, result in
                Button { m.selectEngine(result.id) } label: {
                    HStack(spacing: 5) {
                        Text(result.configuration.name).lineLimit(1)
                        if showsShortcuts, index < 9 {
                            Text("⌘\(index + 1)").font(.system(size: 10)).foregroundStyle(Celadon.muted)
                        }
                        if case .loading = result.phase {
                            ProgressView().controlSize(.mini)
                        } else if case .failed = result.phase {
                            Image(systemName: "exclamationmark.circle")
                                .accessibilityLabel("翻译失败")
                        }
                    }
                    .font(.system(size: 12, weight: m.selectedEngineID == result.id ? .semibold : .regular))
                    .foregroundStyle(m.selectedEngineID == result.id ? Celadon.accent : Celadon.muted)
                    .padding(.horizontal, 4).frame(height: 25)
                    .overlay(alignment: .bottom) {
                        if m.selectedEngineID == result.id {
                            Capsule().fill(Celadon.accent).frame(height: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(PanelControlFeedback())
                .help(result.configuration.model)
                .accessibilityLabel(result.configuration.name + (result.id == m.results.first?.id ? "，首选引擎" : ""))
                .accessibilityValue(m.selectedEngineID == result.id ? "已选中" : "未选中")
                .accessibilityAddTraits(m.selectedEngineID == result.id ? [.isSelected] : [])
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct SpeechButton: View {
    @ObservedObject var player: SpeechPlayer
    let target: SpeechPlayer.Target
    let text: String
    var language: String? = nil
    var available = true

    private var playing: Bool { player.target == target }
    private var title: String { playing ? "停止朗读" : (target == .source ? "朗读原文" : "朗读译文") }
    private var shortcut: String { target == .source ? "⌥S" : "⌥⇧S" }

    var body: some View {
        Button { player.toggle(text: text, target: target, language: language) } label: {
            Image(systemName: playing ? "stop.fill" : "speaker.wave.2")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .foregroundStyle(playing ? Celadon.accent : Celadon.muted)
        .disabled(!playing && (!available || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        .help(!available ? "翻译完成后可朗读译文" : "\(title)（\(shortcut)）")
        .accessibilityLabel(title)
        .accessibilityValue(playing ? "正在朗读" : "未播放")
    }
}

struct SpeechFeedback: View {
    @ObservedObject var player: SpeechPlayer
    var body: some View {
        if let error = player.error {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12)).foregroundStyle(Celadon.warning)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Celadon.warning.opacity(0.10))
        }
    }
}

struct PanelIconButton: View {
    let icon: String
    let title: String
    var hint: String? = nil
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .frame(width: 24, height: 24)
        }
        .foregroundStyle(active ? Celadon.accent : Celadon.muted)
        .help(hint ?? title)
        .accessibilityLabel(title)
    }
}

struct PinButton: View {
    @ObservedObject var m: TranslationModel

    var body: some View {
        PanelIconButton(icon: m.isPinned ? "pin.fill" : "pin",
                        title: m.isPinned ? "取消钉住" : "钉住",
                        hint: m.isPinned ? "取消钉住窗口" : "钉住窗口，点击外部时保持显示",
                        active: m.isPinned) { m.isPinned.toggle() }
            .accessibilityValue(m.isPinned ? "已钉住" : "未钉住")
    }
}

struct CopyButton: View {
    @ObservedObject var m: TranslationModel

    var body: some View {
        PanelIconButton(icon: m.copyFeedback == .copied ? "checkmark" : "doc.on.doc",
                        title: "复制译文",
                        hint: "复制译文（⌘⇧C），复制并关闭（⌘↩）",
                        active: m.copyFeedback == .copied) { m.copySelected() }
            .disabled(!m.hasCopyableOutput)
    }
}

struct PhoneticLine: View {
    let phonetics: Phonetics?
    let phase: TranslationModel.Phase
    let retry: () -> Void

    var body: some View {
        if let ipa = phonetics?.us {
            Text("/\(ipa)/")
                .font(.system(size: 13)).textSelection(.enabled)
                .accessibilityLabel("美式音标，\(ipa)")
        } else if phase == .loading {
            ProgressView().controlSize(.mini).accessibilityLabel("正在获取美式音标")
        } else if case .failed = phase {
            Button("音标获取失败 · 重试", systemImage: "arrow.clockwise", action: retry)
                .foregroundStyle(Celadon.warning).font(.system(size: 12))
        }
    }
}

struct ResultText: View {
    let result: TranslationResult
    var size: CGFloat = 16

    var body: some View {
        if !result.output.isEmpty {
            if result.dictionaryMode {
                let lines = result.output.split(whereSeparator: \.isNewline)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    dictionaryLine(String(line))
                }
                .textSelection(.enabled)
            } else {
                Text(result.output).font(.system(size: size)).lineSpacing(6).textSelection(.enabled)
            }
        } else if result.phase == .loading {
            ProgressView("正在翻译…").controlSize(.small)
                .font(.system(size: 12)).foregroundStyle(Celadon.muted)
        }
        if case .failed(let message) = result.phase {
            WarningText(message: message)
        }
    }

    @ViewBuilder private func dictionaryLine(_ line: String) -> some View {
        switch DictionaryLine.parse(line) {
        case .example(let text):
            Text(text)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Celadon.strip, in: RoundedRectangle(cornerRadius: 8))
        case .sense(let pos, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(pos)
                    .font(.system(size: 11, weight: .semibold)).italic().foregroundStyle(Celadon.accent)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Celadon.strip, in: RoundedRectangle(cornerRadius: 4))
                Text(text).font(.system(size: size)).lineSpacing(6)
            }
        case .plain(let text):
            Text(text).font(.system(size: size)).lineSpacing(6)
        }
    }
}

/// 词典态输出的一行。提示词要求“英文词性缩写 + 空格 + 释义”，但小模型常写成 noun / n（无句点）或中文“名词；”，
/// 这里一并识别并统一成带句点的英文缩写；认不出的行按普通文字显示。
enum DictionaryLine {
    case example(String)
    case sense(pos: String, text: String)
    case plain(String)

    private static let englishPOS: [String: String] = [
        "noun": "n.", "verb": "v.", "adjective": "adj.", "adverb": "adv.", "pronoun": "pron.",
        "preposition": "prep.", "conjunction": "conj.", "interjection": "interj.",
        "n": "n.", "v": "v.", "adj": "adj.", "adv": "adv.", "pron": "pron.", "prep": "prep.",
        "conj": "conj.", "interj": "interj.", "num": "num.", "art": "art.", "aux": "aux."
    ]
    private static let chinesePOS: [(String, String)] = [
        ("助动词", "aux."), ("形容词", "adj."), ("感叹词", "interj."), ("名词", "n."), ("动词", "v."),
        ("副词", "adv."), ("代词", "pron."), ("介词", "prep."), ("连词", "conj."), ("数词", "num."), ("冠词", "art.")
    ]
    private static let separators = CharacterSet(charactersIn: "；;:：、，, ")

    static func parse(_ line: String) -> DictionaryLine {
        if let label = line.range(of: "^(例句|example)[：:]\\s*", options: [.regularExpression, .caseInsensitive]) {
            return .example(String(line[label.upperBound...]))
        }
        if let label = line.range(of: "^[A-Za-z]{1,12}\\.?\\s+", options: .regularExpression) {
            let word = line[label].trimmingCharacters(in: CharacterSet(charactersIn: ". \t")).lowercased()
            let text = String(line[label.upperBound...])
            if let pos = englishPOS[word], !text.isEmpty { return .sense(pos: pos, text: text) }
        }
        for (name, abbreviation) in chinesePOS where line.hasPrefix(name) {
            let rest = line.dropFirst(name.count)
            // 必须紧跟分隔符，避免把“名词性短语”之类的正文误当成词性。
            guard let first = rest.unicodeScalars.first, separators.contains(first) else { continue }
            let text = String(rest).trimmingCharacters(in: separators)
            if !text.isEmpty { return .sense(pos: abbreviation, text: text) }
        }
        return .plain(line)
    }
}

struct WarningText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.system(size: 13)).foregroundStyle(Celadon.warning).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(Celadon.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ReadingScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var bounds = CGRect.zero
    @Namespace private var viewport

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(viewport)) }) { bounds = $0 }
        }
        .coordinateSpace(name: viewport)
        .scrollIndicators(.automatic)
        .mask {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    if bounds.minY < -1 {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    }
                    Rectangle().fill(.black)
                    if bounds.maxY > proxy.size.height + 1 {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
                    }
                }
            }
        }
    }
}
