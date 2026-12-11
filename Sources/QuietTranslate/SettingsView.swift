import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI

struct SettingsView: View {
    private enum Page: String, CaseIterable {
        case engines = "引擎", shortcuts = "快捷键与权限", general = "通用与隐私"

        var icon: String {
            switch self {
            case .engines: "shippingbox"
            case .shortcuts: "keyboard"
            case .general: "lock"
            }
        }
    }

    private enum Shortcut: String, CaseIterable {
        case selection = "划词翻译", input = "输入翻译"
    }

    private enum EditorField: Hashable {
        case name, baseURL, model, apiKey
    }

    private struct StatusMessage: Equatable {
        enum Tone { case neutral, success, warning }
        var text = ""
        var tone: Tone = .neutral
    }

    private enum Template: String, CaseIterable {
        case ollama = "Ollama", lmStudio = "LM Studio", custom = "OpenAI 兼容 / 自定义"

        var baseURL: String {
            switch self {
            case .ollama: "http://localhost:11434/v1"
            case .lmStudio: "http://localhost:1234/v1"
            case .custom: ""
            }
        }
    }

    let applyHotKeys: (HotKeyBinding, HotKeyBinding) -> String?
    let isHotKeyRegistered: (HotKeyBinding) -> Bool
    let captureRegisteredHotKey: (((HotKeyBinding) -> Void)?) -> Void
    let openAccessibility: () -> Void
    @State private var page = Page.engines
    @State private var preferences: EnginePreferences
    @State private var savedPreferences: EnginePreferences
    @State private var general = Settings.general
    @State private var selectedID: String?
    @State private var keys: [String: String] = [:]
    @State private var clearing = Set<String>()
    @State private var status = StatusMessage()
    @State private var busy = false
    @State private var confirmingDelete = false
    @State private var discovered: (engineID: String, address: String, models: [String])?
    @State private var authorized = AXIsProcessTrusted()
    @State private var recording: Shortcut?
    @State private var recordingMonitor: Any?
    @State private var shortcutErrors: [Shortcut: String] = [:]
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @FocusState private var focusedField: EditorField?
    private let loadFailure: String?

    init(applyHotKeys: @escaping (HotKeyBinding, HotKeyBinding) -> String?,
         isHotKeyRegistered: @escaping (HotKeyBinding) -> Bool,
         captureRegisteredHotKey: @escaping (((HotKeyBinding) -> Void)?) -> Void,
         openAccessibility: @escaping () -> Void) {
        self.applyHotKeys = applyHotKeys
        self.isHotKeyRegistered = isHotKeyRegistered
        self.captureRegisteredHotKey = captureRegisteredHotKey
        self.openAccessibility = openAccessibility
        let saved: EnginePreferences
        do {
            saved = try Settings.loadEngines()
            loadFailure = nil
        } catch {
            saved = EnginePreferences(engines: [], preferredID: "")
            loadFailure = error.localizedDescription
        }
        _preferences = State(initialValue: saved)
        _savedPreferences = State(initialValue: saved)
        _selectedID = State(initialValue: saved.engines.isEmpty ? nil : saved.preferredID)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Hairline(vertical: true)
            switch page {
            case .engines: enginePage
            case .shortcuts: shortcutsPage
            case .general: generalPage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Celadon.settingsCanvas)
        .foregroundStyle(Celadon.settingsInk)
        .tint(Celadon.accent)
        .ignoresSafeArea()
        .onChange(of: page) { _, _ in stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            authorized = AXIsProcessTrusted()
            if page == .general { refreshVoices() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: .quietTranslateSettingsDidChange)) { _ in
            // 菜单栏也能切换外观；同步，避免设置页用旧值覆盖。
            let latest = Settings.general
            if latest != general { general = latest }
        }
        .onDisappear { stopRecording() }
        .alert("删除这个引擎？", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive, action: deleteEngine)
        } message: {
            Text("保存后移除该引擎及其凭据。删除首选引擎时，将使用列表中的第一个引擎。")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 2) {
            ForEach(Page.allCases, id: \.self) { item in
                Button {
                    page = item
                    if item == .general { refreshVoices() }
                    if item == .shortcuts { authorized = AXIsProcessTrusted() }
                } label: {
                    Label(item.rawValue, systemImage: item.icon)
                        .font(.system(size: 13, weight: page == item ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(page == item ? Celadon.accent : Celadon.settingsInk)
                .background(page == item ? Celadon.settingsSelected : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityAddTraits(page == item ? .isSelected : [])
                .modifier(PointerCursor())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.top, 42)
        .frame(width: 156)
        .background(Celadon.settingsSidebar)
    }

    private var selectedIndex: Int? { preferences.engines.firstIndex { $0.id == selectedID } }

    private var hasChanges: Bool {
        preferences != savedPreferences || keys.values.contains { !$0.isEmpty } || !clearing.isEmpty
    }

    private var enginePage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                title("翻译引擎")
                Spacer()
                CeladonMenuButton(title: "添加引擎", leadingIcon: "plus", compact: true) {
                    Template.allCases.map { template in
                        CeladonMenuEntry(title: template.rawValue) { addEngine(template) }
                    }
                }
                .fixedSize()
                .disabled(busy || loadFailure != nil)
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)

            if let loadFailure {
                WarningText(message: loadFailure)
                    .padding(.horizontal, 20)
                Spacer(minLength: 0)
            } else if preferences.engines.isEmpty {
                Text("添加引擎，填写服务地址和模型后保存。")
                    .foregroundStyle(Celadon.settingsMuted)
                    .padding(.horizontal, 20)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        engineList
                        if let index = selectedIndex { engineEditor(index) }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 10)
                }
                .disabled(busy)
                Hairline()
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var engineList: some View {
        VStack(spacing: 0) {
            ForEach(preferences.engines) { engine in
                if engine.id != preferences.engines.first?.id { SettingsHairline() }
                Button {
                    selectedID = engine.id
                    focusedField = nil
                    status = StatusMessage()
                } label: {
                    let isSaved = savedPreferences.engines.contains(engine)
                        && (keys[engine.id]?.isEmpty ?? true) && !clearing.contains(engine.id)
                    HStack(spacing: 8) {
                        Circle().fill(isSaved ? Celadon.accent : Celadon.warning)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(engine.name.isEmpty ? "未命名引擎" : engine.name)
                            .fontWeight(.medium).lineLimit(1)
                        if engine.id == preferences.preferredID {
                            Text("首选")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Celadon.accent)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Celadon.accent.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        Spacer(minLength: 4)
                        Text(isSaved ? engine.model : "未保存")
                            .font(.caption)
                            .foregroundStyle(isSaved ? Celadon.settingsMuted : Celadon.warning)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(selectedID == engine.id ? Celadon.settingsSelected : .clear)
                .accessibilityAddTraits(selectedID == engine.id ? .isSelected : [])
                .modifier(PointerCursor())
            }
        }
        .settingsCard()
    }

    private func engineEditor(_ index: Int) -> some View {
        let engine = preferences.engines[index]
        let preferred = engine.id == preferences.preferredID
        let saved = savedPreferences.engines.contains { $0.id == engine.id }
        let isClearingKey = clearing.contains(engine.id)
        let models = discovered.flatMap {
            $0.engineID == engine.id && $0.address == engine.baseURL ? $0.models : nil
        } ?? []

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                sectionLabel("引擎配置")
                VStack(spacing: 0) {
                    fieldRow("名称") {
                        SettingsFieldWell(focused: focusedField == .name, onTap: { focusedField = .name }) {
                            TextField("名称", text: $preferences.engines[index].name, prompt: Text("为引擎命名"))
                                .textFieldStyle(.plain)
                                .focusEffectDisabled()
                                .font(.system(size: 13))
                                .focused($focusedField, equals: .name)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 9)
                        }
                    }
                    SettingsHairline()
                    fieldRow("服务地址") {
                        SettingsFieldWell(focused: focusedField == .baseURL, onTap: { focusedField = .baseURL }) {
                            TextField("服务地址", text: $preferences.engines[index].baseURL,
                                      prompt: Text("http://localhost:端口/v1"))
                                .textFieldStyle(.plain)
                                .focusEffectDisabled()
                                .font(.system(size: 13))
                                .focused($focusedField, equals: .baseURL)
                                .onChange(of: engine.baseURL) { _, _ in
                                    if discovered?.engineID == engine.id { discovered = nil }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 9)
                                .help("OpenAI 兼容的 Base URL，通常以 /v1 结尾")
                        }
                    }
                    SettingsHairline()
                    fieldRow("模型") {
                        SettingsFieldWell(focused: focusedField == .model, onTap: { focusedField = .model }) {
                            HStack(spacing: 0) {
                                TextField("模型", text: $preferences.engines[index].model, prompt: Text("模型 ID"))
                                    .textFieldStyle(.plain)
                                    .focusEffectDisabled()
                                    .font(.system(size: 13))
                                    .focused($focusedField, equals: .model)
                                    .onChange(of: focusedField) { _, field in
                                        if field == .model, models.isEmpty { discoverModels(engine) }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.leading, 9)
                                    .padding(.trailing, models.isEmpty ? 9 : 4)
                                if !models.isEmpty {
                                    Rectangle()
                                        .fill(Celadon.settingsHairline)
                                        .frame(width: 1, height: 14)
                                        .accessibilityHidden(true)
                                    ModelChoices(models: models, selected: $preferences.engines[index].model,
                                                 reload: { check(engine) })
                                }
                            }
                        }
                    }
                    SettingsHairline()
                    fieldRow("API Key", detail: "存入钥匙串，可留空") {
                        SettingsFieldWell(focused: focusedField == .apiKey, warning: isClearingKey,
                                          onTap: { if !isClearingKey { focusedField = .apiKey } }) {
                            HStack(spacing: 4) {
                                SecureField("API Key", text: Binding(
                                    get: { keys[engine.id] ?? "" },
                                    set: {
                                        keys[engine.id] = $0
                                        if discovered?.engineID == engine.id { discovered = nil }
                                    }), prompt: Text(isClearingKey ? "保存后清除" : "留空保留已有密钥"))
                                    .textFieldStyle(.plain)
                                    .focusEffectDisabled()
                                    .font(.system(size: 13))
                                    .focused($focusedField, equals: .apiKey)
                                    .disabled(isClearingKey)
                                    .frame(maxWidth: .infinity)
                                    .padding(.leading, 9)
                                    .padding(.trailing, saved ? 2 : 9)
                                if saved {
                                    WellInlineAction(
                                        title: isClearingKey ? "撤销清除" : "清除密钥",
                                        warning: isClearingKey
                                    ) {
                                        if clearing.contains(engine.id) { clearing.remove(engine.id) }
                                        else {
                                            clearing.insert(engine.id)
                                            if focusedField == .apiKey { focusedField = nil }
                                        }
                                        if discovered?.engineID == engine.id { discovered = nil }
                                    }
                                    .padding(.trailing, 4)
                                }
                            }
                        }
                    }
                }
                .settingsCard()
            }

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text("在翻译窗口中显示")
                    if preferred {
                        Text("· 首选始终显示")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Celadon.settingsMuted)
                    }
                    Spacer(minLength: 8)
                    Toggle("在翻译窗口中显示", isOn: Binding(
                        get: { preferred || preferences.engines[index].showInPopup },
                        set: { preferences.engines[index].showInPopup = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch).controlSize(.small)
                        .modifier(PointerCursor()).disabled(preferred)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                SettingsHairline()
                HStack(spacing: 6) {
                    Text("单词 / 短语使用词典释义")
                    Text(general.dictionaryModeEnabled ? "· 关闭后改查系统牛津词典" : "· 已在通用设置中关闭")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Celadon.settingsMuted)
                    Spacer(minLength: 8)
                    Toggle("单词 / 短语使用词典释义", isOn: $preferences.engines[index].dictionaryMode)
                        .labelsHidden()
                        .toggleStyle(.switch).controlSize(.small)
                        .modifier(PointerCursor()).disabled(!general.dictionaryModeEnabled)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                SettingsHairline()
                HStack {
                    Text("默认引擎")
                    Spacer(minLength: 8)
                    if preferred {
                        Label("当前首选", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Celadon.accent)
                            .frame(minHeight: 25)
                    } else {
                        CeladonButton(title: "设为首选", kind: .secondary(), compact: true) {
                            preferences.preferredID = engine.id
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6.5)
            }
            .settingsCard()

            HStack {
                Text("译文请求会发送到所填服务。")
                    .font(.caption).foregroundStyle(Celadon.settingsMuted)
                Spacer(minLength: 8)
                CeladonButton(title: saved ? "删除引擎" : "删除草稿",
                              kind: .destructive, compact: true, role: .destructive) {
                    if saved { confirmingDelete = true } else { deleteEngine() }
                }
                .disabled(saved && preferences.engines.count <= 1)
            }
            .padding(.horizontal, 2)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if busy {
                ProgressView().controlSize(.small)
            } else if !status.text.isEmpty {
                switch status.tone {
                case .success:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Celadon.accent)
                        .accessibilityHidden(true)
                case .warning:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Celadon.warning)
                        .accessibilityHidden(true)
                case .neutral:
                    EmptyView()
                }
            }
            if !status.text.isEmpty {
                Text(status.text)
                    .font(.caption)
                    .foregroundStyle(status.tone == .warning ? Celadon.warning : Celadon.settingsMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer(minLength: 0)
            if let index = selectedIndex {
                let engine = preferences.engines[index]
                CeladonButton(title: "检查连接", kind: .secondary()) {
                    check(engine)
                }
                .fixedSize()
                .disabled(busy || engine.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            CeladonButton(title: "保存", kind: .primary, minWidth: 74, action: save)
                .keyboardShortcut("s", modifiers: .command)
                .fixedSize()
                .disabled(busy || !hasChanges)
        }
        .padding(.horizontal, 20).padding(.vertical, 11)
        .background(Celadon.settingsFooter)
    }

    private var shortcutsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("快捷键与权限")
            VStack(spacing: 0) {
                shortcutRow(.selection)
                SettingsHairline()
                shortcutRow(.input)
            }
            .settingsCard()

            HStack(spacing: 8) {
                Circle().fill(authorized ? Celadon.accent : Celadon.warning).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                rowLabel("辅助功能", detail: authorized ? "已授权" : "未授权 · 划词翻译需要此权限")
                Spacer()
                CeladonButton(title: "打开系统设置", kind: .secondary(), compact: true, action: openAccessibility)
            }
            .padding(12).settingsCard()
            Text("更改立即生效。按 Esc 取消录制。")
                .font(.caption).foregroundStyle(Celadon.settingsMuted)
                .padding(.horizontal, 2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func shortcutRow(_ shortcut: Shortcut) -> some View {
        let binding = shortcut == .selection ? general.selectionHotKey : general.inputHotKey
        let defaultBinding: HotKeyBinding = shortcut == .selection ? .defaultSelection : .defaultInput
        let warning = shortcutErrors[shortcut] ?? (isHotKeyRegistered(binding) ? nil : "快捷键未启用，请录制新的组合。")
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(shortcut.rawValue)
                if let warning { Text(warning).font(.caption).foregroundStyle(Celadon.warning) }
            }
            Spacer()
            CeladonButton(title: recording == shortcut ? "按下新组合…" : binding.displayString,
                          kind: .secondary(active: recording == shortcut), compact: true) {
                if recording == shortcut { stopRecording() } else { startRecording(shortcut) }
            }
            .monospaced()
            .help("点击录制快捷键").accessibilityLabel("录制" + shortcut.rawValue + "快捷键")
            .accessibilityValue(recording == shortcut ? "正在录制" : binding.displayString)
            Button {
                stopRecording()
                setShortcut(shortcut, to: defaultBinding)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Celadon.settingsMuted)
            .modifier(PanelControlFeedback())
            .help("恢复默认快捷键").accessibilityLabel("恢复" + shortcut.rawValue + "默认快捷键")
            .disabled(binding == defaultBinding && isHotKeyRegistered(binding))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            title("通用与隐私")
            HStack {
                rowLabel("外观", detail: "跟随系统，或固定为浅色、深色；立即生效。")
                Spacer()
                Picker("外观", selection: $general.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().modifier(PointerCursor())
            }
            .padding(12).settingsCard()
            .onChange(of: general.appearance) { _, _ in Settings.saveGeneral(general) }

            VStack(spacing: 0) {
                Toggle(isOn: $general.dictionaryModeEnabled) {
                    rowLabel("单词 / 短语使用词典释义", detail: "显示词性、核心释义和一句英文例句。")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).modifier(PointerCursor()).padding(12)
                SettingsHairline()
                Toggle(isOn: $general.onlinePhoneticsEnabled) {
                    rowLabel("在线获取英文音标", detail: "开启后向剑桥词典查询单词或短语的美式音标；关闭后不发出该请求。")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).modifier(PointerCursor()).padding(12)
            }
            .settingsCard()
            .onChange(of: general.dictionaryModeEnabled) { _, _ in Settings.saveGeneral(general) }
            .onChange(of: general.onlinePhoneticsEnabled) { _, _ in Settings.saveGeneral(general) }

            HStack {
                rowLabel("朗读语音", detail: "自动模式优先使用对应语言的高品质语音。")
                Spacer()
                CeladonMenuButton(
                    title: voices.first { $0.identifier == general.voiceID }.map(voiceTitle) ?? "自动",
                    compact: true
                ) {
                    var items = [CeladonMenuEntry(title: "自动", checked: general.voiceID == nil) {
                        chooseVoice(nil)
                    }]
                    for language in voiceLanguages {
                        let langName = Locale.current.localizedString(forIdentifier: language) ?? language
                        let langVoices = voices.filter { $0.language == language }.map { voice in
                            CeladonMenuEntry(title: voiceTitle(voice), checked: voice.identifier == general.voiceID) {
                                chooseVoice(voice.identifier)
                            }
                        }
                        items.append(CeladonMenuEntry(title: langName, children: langVoices))
                    }
                    return items
                }
                .fixedSize()
                .accessibilityLabel("朗读语音")
            }
            .padding(12).settingsCard()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var voiceLanguages: [String] { Set(voices.map(\.language)).sorted() }

    private func refreshVoices() {
        voices = AVSpeechSynthesisVoice.speechVoices().sorted {
            if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func voiceTitle(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: "\(voice.name)（高级）"
        case .enhanced: "\(voice.name)（增强）"
        default: voice.name
        }
    }

    private func chooseVoice(_ identifier: String?) {
        general.voiceID = identifier
        Settings.saveGeneral(general)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Celadon.settingsMuted)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func rowLabel(_ label: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
            if let detail {
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Celadon.settingsMuted)
            }
        }
    }

    private func fieldRow<Content: View>(_ label: String, detail: String? = nil,
                                         @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            rowLabel(label, detail: detail)
                .frame(width: 108, alignment: .leading)
                .accessibilityHidden(true)
            content()
                .labelsHidden()
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func startRecording(_ shortcut: Shortcut) {
        stopRecording()
        recording = shortcut
        shortcutErrors[shortcut] = nil
        captureRegisteredHotKey { binding in setShortcut(shortcut, to: binding) }
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if !event.isARepeat { record(event, for: shortcut) }
            return nil
        }
    }

    private func stopRecording() {
        guard recording != nil else { return }
        if let recordingMonitor { NSEvent.removeMonitor(recordingMonitor) }
        recordingMonitor = nil
        recording = nil
        captureRegisteredHotKey(nil)
    }

    private func record(_ event: NSEvent, for shortcut: Shortcut) {
        let flags = event.modifierFlags
        var modifiers = 0
        for (flag, value) in [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey),
                              (.shift, shiftKey), (.command, cmdKey)] where flags.contains(flag) {
            modifiers |= value
        }
        if event.keyCode == UInt16(kVK_Escape), modifiers == 0 { stopRecording(); return }
        let key: String
        switch Int(event.keyCode) {
        case kVK_Space: key = "空格"
        case kVK_Return, kVK_ANSI_KeypadEnter: key = "↩"
        case kVK_Escape: key = "Esc"
        case kVK_Tab: key = "⇥"
        case kVK_Delete: key = "⌫"
        case kVK_LeftArrow: key = "←"
        case kVK_RightArrow: key = "→"
        case kVK_UpArrow: key = "↑"
        case kVK_DownArrow: key = "↓"
        default:
            let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
            key = characters.unicodeScalars.contains {
                CharacterSet.alphanumerics.contains($0) || CharacterSet.punctuationCharacters.contains($0)
                    || CharacterSet.symbols.contains($0) && !(0xE000...0xF8FF).contains($0.value)
            } ? characters : "键码 \(event.keyCode)"
        }
        let binding = HotKeyBinding(keyCode: Int(event.keyCode), modifiers: modifiers, key: key)
        guard binding.isValid else {
            shortcutErrors[shortcut] = "请同时按下 ⌘、⌥ 或 ⌃ 中的至少一个键。"
            return
        }
        setShortcut(shortcut, to: binding)
    }

    private func setShortcut(_ shortcut: Shortcut, to binding: HotKeyBinding) {
        let selection = shortcut == .selection ? binding : general.selectionHotKey
        let input = shortcut == .input ? binding : general.inputHotKey
        if let conflict = applyHotKeys(selection, input) {
            shortcutErrors[shortcut] = conflict
            return
        }
        general = Settings.general
        shortcutErrors.removeAll()
        stopRecording()
    }

    private func addEngine(_ template: Template) {
        let name = template == .custom ? "" : template.rawValue
        let engine = EngineConfiguration(name: name, baseURL: template.baseURL, model: "")
        if preferences.engines.isEmpty { preferences.preferredID = engine.id }
        preferences.engines.append(engine)
        selectedID = engine.id
        focusedField = .name
        status = StatusMessage()
    }

    private func deleteEngine() {
        guard let selectedID else { return }
        preferences.engines.removeAll { $0.id == selectedID }
        keys[selectedID] = nil
        clearing.remove(selectedID)
        if discovered?.engineID == selectedID { discovered = nil }
        if preferences.preferredID == selectedID { preferences.preferredID = preferences.engines.first?.id ?? "" }
        self.selectedID = preferences.engines.isEmpty ? nil : preferences.preferredID
        focusedField = nil
        status = StatusMessage()
    }

    private func save() {
        var saved = preferences
        for i in saved.engines.indices {
            saved.engines[i].name = saved.engines[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
            saved.engines[i].baseURL = saved.engines[i].baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            saved.engines[i].model = saved.engines[i].model.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do { try saved.validate() } catch {
            status = StatusMessage(text: error.localizedDescription, tone: .warning)
            return
        }
        let savedKeys = keys, cleared = clearing
        busy = true
        Task {
            defer { busy = false }
            do {
                let message = try await Task.detached { try Settings.saveEngines(saved, keys: savedKeys, clearing: cleared) }.value
                status = StatusMessage(text: message, tone: .success)
                preferences = saved
                savedPreferences = saved
                keys = [:]
                clearing = []
            } catch {
                status = StatusMessage(text: error.localizedDescription, tone: .warning)
            }
        }
    }

    // 聚焦模型输入框时静默获取模型列表：不锁定表单、不改状态文字，失败时仍可手动输入。
    private func discoverModels(_ engine: EngineConfiguration) {
        guard !busy, !engine.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let key = clearing.contains(engine.id) ? "" : keys[engine.id].flatMap { $0.isEmpty ? nil : $0 }
        Task {
            guard let models = try? await Translator.fetchModels(engine, keyOverride: key), !models.isEmpty,
                  let current = preferences.engines.first(where: { $0.id == engine.id }),
                  current.baseURL == engine.baseURL else { return }
            discovered = (engine.id, engine.baseURL, models)
        }
    }

    private func check(_ engine: EngineConfiguration) {
        let key = clearing.contains(engine.id) ? "" : keys[engine.id].flatMap { $0.isEmpty ? nil : $0 }
        busy = true
        status = StatusMessage(text: "正在获取模型…", tone: .neutral)
        Task {
            defer { busy = false }
            do {
                let models = try await Translator.fetchModels(engine, keyOverride: key)
                discovered = (engine.id, engine.baseURL, models)
                if models.isEmpty {
                    status = StatusMessage(text: "连接成功，服务未返回可用模型。", tone: .warning)
                } else if engine.model.isEmpty || models.contains(engine.model) {
                    status = StatusMessage(text: "已发现 \(models.count) 个模型。", tone: .success)
                } else {
                    status = StatusMessage(text: TranslateError.modelMissing(engine.model).localizedDescription,
                                           tone: .warning)
                }
            } catch {
                discovered = nil
                status = StatusMessage(text: error.localizedDescription, tone: .warning)
            }
        }
    }
}

/// 无框凹陷青雾输入槽：常态无硬描边，悬停微沉，聚焦浮现青瓷细环。
private struct SettingsFieldWell<Content: View>: View {
    let focused: Bool
    var warning = false
    var onTap: () -> Void = {}
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let fill: Color = focused
            ? Celadon.settingsWellFocused
            : (warning ? Celadon.warning.opacity(0.09)
               : (isHovered ? Celadon.settingsWellHover : Celadon.settingsWell))
        content()
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background {
                shape.fill(fill)
                    .onTapGesture(perform: onTap)
            }
            .clipShape(shape)
            .overlay {
                if focused {
                    shape.strokeBorder(Celadon.accent, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: focused ? Celadon.accent.opacity(0.16) : .clear, radius: 2.5)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct WellInlineAction: View {
    let title: String
    var warning = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(warning ? Celadon.warning : (isHovered ? Celadon.accent : Celadon.settingsMuted))
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(
                    isHovered ? (warning ? Celadon.warning.opacity(0.12) : Celadon.accent.opacity(0.10)) : .clear,
                    in: shape
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .modifier(PointerCursor())
    }
}

private struct ModelChoices: View {
    let models: [String]
    @Binding var selected: String
    let reload: () -> Void
    @State private var presented = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        Button {
            query = ""
            presented.toggle()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Celadon.settingsMuted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PanelControlFeedback(isPressed: presented))
        .help("选择已发现的模型").accessibilityLabel("选择已发现的模型")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsFieldWell(focused: searchFocused, onTap: { searchFocused = true }) {
                    TextField("搜索模型", text: $query)
                        .textFieldStyle(.plain)
                        .focusEffectDisabled()
                        .font(.system(size: 13))
                        .focused($searchFocused)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 9)
                        .accessibilityLabel("搜索模型")
                }
                let visible = models.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visible, id: \.self) { id in
                            Button {
                                selected = id
                                presented = false
                            } label: {
                                HStack {
                                    Text(id).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    if selected == id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(Celadon.accent)
                                    }
                                }
                                .padding(.horizontal, 6).padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).modifier(PanelControlFeedback())
                            .accessibilityAddTraits(selected == id ? .isSelected : [])
                        }
                    }
                }
                .frame(height: min(180, max(24, CGFloat(visible.count) * 26)))
                if visible.isEmpty { Text("没有匹配的模型").foregroundStyle(Celadon.settingsMuted) }
                Hairline()
                CeladonButton(title: "重新获取", kind: .secondary(), compact: true) {
                    presented = false
                    reload()
                }
            }
            .padding(10).frame(width: 256)
            .background(Celadon.settingsCanvas)
        }
    }
}

private struct SettingsHairline: View {
    var inset: CGFloat = 12
    var body: some View {
        Rectangle()
            .fill(Celadon.settingsHairline)
            .frame(height: 0.5)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

private extension View {
    func settingsCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return background(Celadon.settingsCard, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Celadon.settingsCardEdge, lineWidth: 0.5).allowsHitTesting(false) }
    }
}
