import Foundation
import NaturalLanguage
import Security
import Carbon.HIToolbox

struct HotKeyBinding: Codable, Hashable {
    let keyCode: Int
    let modifiers: Int
    let key: String

    static let defaultSelection = Self(keyCode: kVK_ANSI_D, modifiers: optionKey, key: "D")
    static let defaultInput = Self(keyCode: kVK_ANSI_T, modifiers: optionKey, key: "T")
    private static let modifiersMask = cmdKey | optionKey | controlKey | shiftKey

    var isValid: Bool {
        (0...127).contains(keyCode) && !key.isEmpty &&
        modifiers & (cmdKey | optionKey | controlKey) != 0 && modifiers & ~Self.modifiersMask == 0
    }

    var displayString: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }
}

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
}

struct GeneralPreferences: Codable, Equatable {
    var onlinePhoneticsEnabled = false
    var dictionaryModeEnabled = true
    var selectionHotKey = HotKeyBinding.defaultSelection
    var inputHotKey = HotKeyBinding.defaultInput
    var voiceID: String?
    var appearance = AppearanceMode.system
}

// 新增字段时旧配置不含该键；逐项容错，避免丢失已保存的快捷键等设置。
extension GeneralPreferences {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        onlinePhoneticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .onlinePhoneticsEnabled) ?? onlinePhoneticsEnabled
        dictionaryModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .dictionaryModeEnabled) ?? dictionaryModeEnabled
        selectionHotKey = try c.decodeIfPresent(HotKeyBinding.self, forKey: .selectionHotKey) ?? selectionHotKey
        inputHotKey = try c.decodeIfPresent(HotKeyBinding.self, forKey: .inputHotKey) ?? inputHotKey
        voiceID = try c.decodeIfPresent(String.self, forKey: .voiceID)
        appearance = (try? c.decodeIfPresent(AppearanceMode.self, forKey: .appearance)).flatMap { $0 } ?? .system
    }
}

extension Notification.Name {
    static let quietTranslateSettingsDidChange = Self("QuietTranslate.SettingsDidChange")
}

struct EngineConfiguration: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var baseURL: String
    var model: String
    var showInPopup = false
    /// 翻译专用模型（如 Hy-MT）无法按词典格式输出，可单独关闭，单词与短语改走直译。
    var dictionaryMode = true
}

// 旧配置不含 dictionaryMode；逐项容错，避免整份引擎配置读取失败。
extension EngineConfiguration {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        model = try c.decode(String.self, forKey: .model)
        showInPopup = try c.decodeIfPresent(Bool.self, forKey: .showInPopup) ?? false
        dictionaryMode = try c.decodeIfPresent(Bool.self, forKey: .dictionaryMode) ?? true
    }
}

struct EnginePreferences: Codable, Equatable {
    var engines: [EngineConfiguration]
    var preferredID: String

    var popupEngines: [EngineConfiguration] {
        engines.filter { $0.id == preferredID } + engines.filter { $0.id != preferredID && $0.showInPopup }
    }

    func validate() throws {
        guard !engines.isEmpty, engines.contains(where: { $0.id == preferredID }),
              Set(engines.map(\.id)).count == engines.count else {
            throw Settings.error("请保留至少一个引擎，并选择首选引擎。")
        }
        for engine in engines {
            guard !engine.id.isEmpty, !engine.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !engine.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Settings.error("每个引擎都需要填写名称和模型。")
            }
            guard let url = URL(string: engine.baseURL), let scheme = url.scheme,
                  ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw Settings.error("“\(engine.name)”的服务地址无效，请填写 http 或 https base URL，凭据请填入 API Key。")
            }
        }
    }
}

enum Settings {
    private static let d = UserDefaults.standard
    static let maxInput = 5000
    static let timeout: TimeInterval = 60

    static var general: GeneralPreferences {
        guard let data = d.data(forKey: "generalPreferences"),
              let saved = try? JSONDecoder().decode(GeneralPreferences.self, from: data) else {
            return GeneralPreferences()
        }
        return saved
    }

    static func saveGeneral(_ preferences: GeneralPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        d.set(data, forKey: "generalPreferences")
        NotificationCenter.default.post(name: .quietTranslateSettingsDidChange, object: nil)
    }

    static func error(_ message: String) -> NSError {
        NSError(domain: "QuietTranslate.Settings", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func loadEngines() throws -> EnginePreferences {
        if d.object(forKey: "enginePreferences") != nil {
            do {
                guard let data = d.data(forKey: "enginePreferences") else { throw Self.error("配置格式无效") }
                let preferences = try JSONDecoder().decode(EnginePreferences.self, from: data)
                try preferences.validate()
                return preferences
            } catch {
                throw Self.error("无法读取引擎配置，原配置已保留。请检查本机配置后重新打开设置。")
            }
        }
        // Only migrate complete, explicitly stored legacy engines; never supply service defaults.
        var engines: [EngineConfiguration] = []
        for (id, name, urlKey, modelKey) in [("local", "本地模型", "baseURL", "model"),
                                             ("cpa", "CPA", "cpaBaseURL", "cpaModel")] {
            if let url = d.string(forKey: urlKey), let model = d.string(forKey: modelKey) {
                let engine = EngineConfiguration(id: id, name: name, baseURL: url, model: model,
                                                 showInPopup: id == "local" || d.bool(forKey: "cpaEnabled"))
                if (try? EnginePreferences(engines: [engine], preferredID: id).validate()) != nil {
                    engines.append(engine)
                }
            }
        }
        return EnginePreferences(engines: engines, preferredID: engines.first?.id ?? "")
    }

    /// Validate before touching credentials; commit configuration before cleaning up removed credentials.
    static func saveEngines(_ preferences: EnginePreferences, keys: [String: String], clearing: Set<String>) throws -> String {
        try preferences.validate()
        let old = try loadEngines()
        let data = try JSONEncoder().encode(preferences)
        for engine in preferences.engines {
            if clearing.contains(engine.id) {
                try saveKey("", for: engine.id)
            } else if let key = keys[engine.id], !key.isEmpty {
                try saveKey(key, for: engine.id)
            } else if engine.id == "local", let legacy = d.string(forKey: "apiKey"), !legacy.isEmpty {
                try saveKey(readKey(for: engine.id), for: engine.id)
            }
        }
        d.set(data, forKey: "enginePreferences")
        d.removeObject(forKey: "apiKey")
        do {
            for engine in old.engines where !preferences.engines.contains(where: { $0.id == engine.id }) {
                try saveKey("", for: engine.id)
            }
        } catch {
            return "配置已保存，但未能清理已删除引擎的钥匙串凭据：" + error.localizedDescription
        }
        return "已保存，下次翻译生效。"
    }

    private static func keyQuery(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.quiettranslate",
         kSecAttrAccount as String: id == "cpa" ? "cpa-api-key" : "engine-" + id + "-api-key"]
    }

    static func readKey(for id: String) throws -> String {
        var query = keyQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return id == "local" ? d.string(forKey: "apiKey") ?? "" : "" }
        guard status == errSecSuccess, let data = result as? Data else {
            throw error("无法读取引擎凭据，请允许钥匙串访问，或在引擎设置中重新填写 API Key。")
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func saveKey(_ key: String, for id: String) throws {
        let query = keyQuery(id)
        let status: OSStatus
        if key.isEmpty {
            let deleted = SecItemDelete(query as CFDictionary)
            status = deleted == errSecItemNotFound ? errSecSuccess : deleted
        } else {
            let attributes = [kSecValueData as String: Data(key.utf8)]
            let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if updated == errSecItemNotFound {
                status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            } else { status = updated }
        }
        guard status == errSecSuccess else {
            throw error("无法保存引擎凭据，请检查钥匙串是否已解锁。")
        }
    }
}


enum Direction: String, CaseIterable, Identifiable {
    case auto, toChinese, toEnglish
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "自动 中⇄英"
        case .toChinese: "→ 简体中文"
        case .toEnglish: "→ 英语"
        }
    }
    func target(for text: String) -> String {
        switch self {
        case .toChinese: return "Simplified Chinese"
        case .toEnglish: return "English"
        case .auto:
            var han = 0
            var latin = 0
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x3041...0x3096, 0x30A1...0x30FA, 0x31F0...0x31FF, 0xFF66...0xFF9D,
                     0x1100...0x11FF, 0x3131...0x318E, 0xAC00...0xD7A3:
                    return "Simplified Chinese"
                case 0x41...0x5A, 0x61...0x7A:
                    latin += 1
                default:
                    if scalar.properties.isIdeographic { han += 1 }
                }
            }
            guard han > 0 else { return "Simplified Chinese" }
            if han + latin <= 12 { return han >= latin ? "English" : "Simplified Chinese" }
            switch NLLanguageRecognizer.dominantLanguage(for: text) {
            case .simplifiedChinese, .traditionalChinese: return "English"
            case nil, .undetermined: return han >= latin ? "English" : "Simplified Chinese"
            default: return "Simplified Chinese"
            }
        }
    }
}
