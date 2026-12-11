import SwiftUI

struct TranslationResult: Identifiable {
    let configuration: EngineConfiguration
    var id: String { configuration.id }
    var hasRequested = false
    var dictionaryMode = false
    var output = ""
    var phase = TranslationModel.Phase.idle
}

@MainActor
final class TranslationModel: ObservableObject {
    enum Phase: Equatable { case idle, loading, done, failed(String) }
    enum CopyFeedback { case copied, failed }
    @Published var source = "" {
        didSet { if source != oldValue { invalidateTranslation() } }
    }
    @Published var direction = Direction.auto {
        didSet { if direction != oldValue { invalidateTranslation() } }
    }
    let speech = SpeechPlayer()
    @Published var isPinned = false
    @Published var results: [TranslationResult] = []
    @Published private(set) var selectedEngineID: String?
    @Published var configurationError: String?
    @Published private(set) var phonetics: Phonetics?
    @Published private(set) var phoneticPhase = Phase.idle
    @Published private(set) var outputPhonetics: Phonetics?
    @Published private(set) var outputPhoneticPhase = Phase.idle
    @Published private(set) var copyFeedback: CopyFeedback?

    var selectedResult: TranslationResult? { results.first { $0.id == selectedEngineID } }
    var hasCopyableOutput: Bool {
        !(selectedResult?.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
    var outputSpeechLanguage: String {
        guard direction.target(for: source) == "English" else { return "zh-CN" }
        return Phonetics.supports(selectedResult?.output ?? "") ? "en-US" : "en"
    }

    private var tasks: [String: Task<Void, Never>] = [:]
    private var phoneticTask: Task<Void, Never>?
    private var phoneticRequestID: UUID?
    private var outputPhoneticTask: Task<Void, Never>?
    private var outputPhoneticRequestID: UUID?
    private let phoneticLookup: (String) async throws -> Phonetics
    private var requestIDs: [String: UUID] = [:]
    private var feedbackTask: Task<Void, Never>?

    private var translatedSource = ""
    private var translatedDirection = Direction.auto
    private var needsTranslation: Bool {
        source != translatedSource || direction != translatedDirection || settingsChanged
    }
    private var settingsChanged: Bool {
        (try? Settings.loadEngines().popupEngines) != results.map(\.configuration)
    }

    init(phoneticLookup: @escaping (String) async throws -> Phonetics = Phonetics.lookup) {
        self.phoneticLookup = phoneticLookup
        speech.voicePreference = { Settings.general.voiceID }
        reset()
    }

    func translate() {
        translate(using: nil)
    }

    func translate(using engineID: String?) {
        reset(preservingPin: true)
        translatedSource = source
        translatedDirection = direction
        if let engineID, results.contains(where: { $0.id == engineID }) { selectedEngineID = engineID }
        if !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           source.count <= Settings.maxInput, let engine = selectedResult?.configuration {
            start(engine)
            startPhonetics()
        }
    }

    func selectEngine(_ engine: String) {
        guard results.contains(where: { $0.id == engine }) else { return }
        if needsTranslation {
            translate()
        }
        guard let result = results.first(where: { $0.id == engine }) else { return }
        if selectedEngineID != engine {
            speech.stop()
            clearCopyFeedback()
            selectedEngineID = engine
            retryOutputPhonetics()
        }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              source.count <= Settings.maxInput, !result.hasRequested else { return }
        start(result.configuration)
    }

    func retry(_ engine: String) {
        speech.stop()
        if needsTranslation {
            translate(using: engine)
            return
        }
        guard let index = results.firstIndex(where: { $0.id == engine }) else { return }
        let configuration = results[index].configuration
        cancel(engine)
        if selectedEngineID == engine { clearOutputPhonetics() }
        results[index] = TranslationResult(configuration: configuration)
        start(configuration)
    }

    private func start(_ engine: EngineConfiguration) {
        let text = source, direction = direction, id = UUID()
        let wantsDictionary = Settings.general.dictionaryModeEnabled &&
            Phonetics.supports(text) && direction.target(for: text) == "Simplified Chinese"
        // 引擎关闭词典释义时改查系统牛津词典；查不到再由该引擎直译。
        let dictionaryMode = wantsDictionary && engine.dictionaryMode
        let systemDictionary = wantsDictionary && !engine.dictionaryMode
        requestIDs[engine.id] = id
        guard let index = results.firstIndex(where: { $0.id == engine.id }) else { return }
        results[index].phase = .loading
        results[index].hasRequested = true
        results[index].dictionaryMode = dictionaryMode
        tasks[engine.id] = Task {
            defer {
                if requestIDs[engine.id] == id {
                    requestIDs[engine.id] = nil
                    tasks[engine.id] = nil
                }
            }
            do {
                try Task.checkCancellation()
                if systemDictionary, let entry = await Task.detached(operation: { SystemDictionary.lookup(text) }).value {
                    guard requestIDs[engine.id] == id,
                          let i = results.firstIndex(where: { $0.id == engine.id }) else { return }
                    results[i].dictionaryMode = true
                    results[i].output = entry
                    results[i].phase = .done
                    return
                }
                try Task.checkCancellation()
                for try await chunk in Translator.stream(text, direction: direction, engine: engine,
                                                         dictionaryMode: dictionaryMode) {
                    guard requestIDs[engine.id] == id,
                          let i = results.firstIndex(where: { $0.id == engine.id }) else { return }
                    results[i].output += chunk
                }
                guard requestIDs[engine.id] == id,
                      let i = results.firstIndex(where: { $0.id == engine.id }) else { return }
                results[i].phase = .done
                if selectedEngineID == engine.id { retryOutputPhonetics() }
            } catch is CancellationError {
            } catch {
                guard requestIDs[engine.id] == id,
                      let i = results.firstIndex(where: { $0.id == engine.id }) else { return }
                results[i].phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel(_ engine: String) {
        requestIDs[engine] = nil
        tasks.removeValue(forKey: engine)?.cancel()
        if let i = results.firstIndex(where: { $0.id == engine }), case .loading = results[i].phase {
            results[i].phase = .idle
        }
    }

    func cancel() {
        speech.stop()
        clearCopyFeedback()
        cancelPhonetics()
        clearOutputPhonetics()
        for engine in Array(tasks.keys) { cancel(engine) }
    }

    func retryPhonetics() {
        startPhonetics()
    }

    func retryOutputPhonetics() {
        clearOutputPhonetics()
        guard Settings.general.onlinePhoneticsEnabled, let result = selectedResult, result.phase == .done,
              direction.target(for: source) == "English", Phonetics.supports(result.output) else { return }
        let id = UUID()
        outputPhoneticRequestID = id
        outputPhoneticPhase = .loading
        outputPhoneticTask = Task {
            do {
                try Task.checkCancellation()
                let value = try await phoneticLookup(result.output)
                guard !Task.isCancelled, outputPhoneticRequestID == id else { return }
                outputPhonetics = value
                outputPhoneticPhase = .done
            } catch {
                guard !Task.isCancelled, outputPhoneticRequestID == id else { return }
                outputPhoneticPhase = .failed("未能获取音标")
            }
        }
    }

    private func clearOutputPhonetics() {
        outputPhoneticRequestID = nil
        outputPhoneticTask?.cancel()
        outputPhoneticTask = nil
        outputPhonetics = nil
        outputPhoneticPhase = .idle
    }

    /// 重新打开输入窗口时调用：引擎配置变了就清掉旧译文，保留原文与方向，不自动重译。
    func reloadEnginesIfChanged() {
        guard settingsChanged else { return }
        reset(preservingPin: true)
        startPhonetics()
    }

    private func invalidateTranslation() {
        cancel()
        clearPhonetics()
        if results.contains(where: { $0.hasRequested || $0.phase != .idle || !$0.output.isEmpty }) {
            results = results.map { TranslationResult(configuration: $0.configuration) }
        }
    }

    private func startPhonetics() {
        clearPhonetics()
        let text = source, id = UUID()
        guard Settings.general.onlinePhoneticsEnabled, Phonetics.supports(text) else { return }
        phoneticRequestID = id
        phoneticPhase = .loading
        phoneticTask = Task {
            do {
                try Task.checkCancellation()
                let result = try await phoneticLookup(text)
                guard !Task.isCancelled, phoneticRequestID == id else { return }
                phonetics = result
                phoneticPhase = .done
            } catch {
                guard !Task.isCancelled, phoneticRequestID == id else { return }
                phoneticPhase = .failed("未能获取音标")
            }
        }
    }

    func cancelPhonetics() {
        phoneticRequestID = nil
        phoneticTask?.cancel()
        phoneticTask = nil
        if case .loading = phoneticPhase { phoneticPhase = .idle }
    }

    private func clearPhonetics() {
        cancelPhonetics()
        phonetics = nil
        phoneticPhase = .idle
    }

    func stopOnlinePhonetics() {
        clearPhonetics()
        clearOutputPhonetics()
    }
    func reset(preservingPin: Bool = false) {
        if !preservingPin { isPinned = false }
        cancel()
        clearPhonetics()
        do {
            results = try Settings.loadEngines().popupEngines.map { TranslationResult(configuration: $0) }
            selectedEngineID = results.first?.id
            configurationError = results.isEmpty ? "请先在设置中添加翻译引擎，填写服务地址和模型并保存。" : nil
        } catch {
            results = []
            selectedEngineID = nil
            configurationError = error.localizedDescription
        }
    }
    func fail(_ message: String) {
        reset(preservingPin: true)
        translatedSource = source
        translatedDirection = direction
        for i in results.indices { results[i].phase = .failed(message) }
    }

    @discardableResult
    func copySelected() -> Bool {
        guard let id = selectedEngineID, hasCopyableOutput else { return false }
        clearCopyFeedback()
        let copied = copy(id)
        copyFeedback = copied ? .copied : .failed
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.copyFeedback = nil
        }
        return copied
    }

    private func clearCopyFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        copyFeedback = nil
    }
    @discardableResult
    func copy(_ engine: String, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let result = results.first(where: { $0.id == engine }),
              !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(result.output, forType: .string)
    }
}
