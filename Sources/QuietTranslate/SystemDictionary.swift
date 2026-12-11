import Foundation

/// 离线查询系统自带的“牛津英汉汉英词典”，供关闭了词典释义的引擎（如 Hy-MT 等翻译专用模型）显示单词与短语的词性、释义和例句。
/// 公开接口只能按词典 App 的排序取第一本词典，可能返回英英释义；指定词典只能动态加载 DictionaryServices 的私有接口。
/// 接口或词典缺失、查不到精确匹配的词头时返回 nil，由调用方回到直译。
enum SystemDictionary {
    private typealias CopySet = @convention(c) () -> Unmanaged<CFSet>?
    private typealias GetString = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
    private typealias CopyRecords = @convention(c) (CFTypeRef, CFString, UnsafeRawPointer?, Int) -> Unmanaged<CFArray>?
    private typealias CopyData = @convention(c) (CFTypeRef, Int) -> Unmanaged<CFString>?

    private struct API {
        let dictionary: CFTypeRef
        let records: CopyRecords
        let headword: GetString
        let data: CopyData
    }

    private static let identifier = "com.apple.dictionary.zh_CN-en.OCD"
    private static let maxLines = 2, maxSenses = 3

    private static let api: API? = {
        let path = "/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices"
        guard let handle = dlopen(path, RTLD_NOW),
              let available = dlsym(handle, "DCSCopyAvailableDictionaries"),
              let identify = dlsym(handle, "DCSDictionaryGetIdentifier"),
              let records = dlsym(handle, "DCSCopyRecordsForSearchString"),
              let headword = dlsym(handle, "DCSRecordGetHeadword"),
              let data = dlsym(handle, "DCSRecordCopyData") else { return nil }
        let identifierOf = unsafeBitCast(identify, to: GetString.self)
        guard let all = unsafeBitCast(available, to: CopySet.self)()?.takeRetainedValue() as NSSet?,
              let dictionary = all.first(where: {
                  identifierOf($0 as CFTypeRef)?.takeUnretainedValue() as String? == identifier
              }) else { return nil }
        return API(dictionary: dictionary as CFTypeRef, records: unsafeBitCast(records, to: CopyRecords.self),
                   headword: unsafeBitCast(headword, to: GetString.self), data: unsafeBitCast(data, to: CopyData.self))
    }()

    /// 返回与模型词典态相同的文本：每行“词性缩写 释义；释义”，末行“例句：英文例句”。
    static func lookup(_ raw: String) -> String? {
        let query = normalize(raw)
        guard !query.isEmpty, let api,
              let records = api.records(api.dictionary, query as CFString, nil, 0)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        var entries: [Entry] = []
        for record in records {
            // 搜索会按拼音等模糊命中（run → 闰 rùn），只接受词头完全一致的记录。
            guard let headword = api.headword(record)?.takeUnretainedValue() as String?, normalize(headword) == query,
                  let html = api.data(record, 0)?.takeRetainedValue() as String?,
                  let entry = Entry(html: html, query: query) else { continue }
            entries.append(entry)
        }
        return format(entries)
    }

    private static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'").lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 同一词头可能分成多个词条（bank 的“河岸”与“银行”）；同词性的释义按词条轮流取，避免只显示第一个词条的义项。
    private static func format(_ entries: [Entry]) -> String? {
        var order: [String] = [], groups: [String: [[String]]] = [:]
        for entry in entries {
            for (pos, senses) in entry.senses where !senses.isEmpty {
                if groups[pos] == nil { order.append(pos) }
                groups[pos, default: []].append(senses)
            }
        }
        var lines: [String] = []
        for pos in order.prefix(maxLines) {
            let lists = groups[pos] ?? []
            var picked: [String] = []
            for index in 0..<(lists.map(\.count).max() ?? 0) {
                for list in lists where index < list.count && !picked.contains(list[index]) {
                    picked.append(list[index])
                }
            }
            lines.append(pos + " " + picked.prefix(maxSenses).joined(separator: "；"))
        }
        guard !lines.isEmpty else { return nil }
        if let example = entries.lazy.compactMap(\.example).first { lines.append("例句：" + example) }
        return lines.joined(separator: "\n")
    }

    private struct Entry {
        var senses: [(String, [String])] = []
        var example: String?

        /// 释义结构：gramb 为一个词性块（ps 为词性），semb 为一个义项，trans 为中文释义（ty_pinyin 为拼音），exg 内为例句。
        /// 短语动词位于主词条的 pvsec 中，以 pv 标出词头。
        init?(html: String, query: String) {
            guard let document = try? XMLDocument(xmlString: html, options: []),
                  let entry = Self.first(in: document.rootElement(), where: { Self.classes($0).contains("entry") })
            else { return nil }
            let title = (entry.attribute(forName: "d:title")?.stringValue).map(SystemDictionary.normalize)
            let scope: XMLElement
            if title == query {
                scope = entry
            } else if let section = Self.all(in: entry, where: { Self.classes($0).contains("pvsec") }).first(where: {
                Self.first(in: $0, where: { Self.classes($0).contains("pv") })
                    .map { SystemDictionary.normalize(Self.text($0)) } == query
            }) {
                scope = section
            } else { return nil }
            // 主词条范围内排除短语动词、习语等子词条，只取顶层词性块。
            let blocks = Self.all(in: scope, where: { Self.classes($0).contains("gramb") }, skipping: scope === entry ? ["pvsec", "pgr"] : [])
            for block in blocks {
                guard let pos = Self.first(in: block, where: { Self.classes($0).contains("ps") })
                    .flatMap({ Self.abbreviation(Self.text($0)) }) else { continue }
                let meanings = Self.all(in: block, where: { Self.classes($0).contains("semb") })
                let senses = (meanings.isEmpty ? [block] : meanings).compactMap(Self.firstTranslation)
                if let index = self.senses.firstIndex(where: { $0.0 == pos }) {
                    self.senses[index].1 += senses.filter { !self.senses[index].1.contains($0) }
                } else {
                    self.senses.append((pos, senses))
                }
                if example == nil {
                    example = Self.all(in: block, where: { Self.classes($0).contains("ex") })
                        .map { Self.text($0) }
                        .first { $0.split(separator: " ").count >= 3 && $0.range(of: "\\b(sb|sth)\\b", options: .regularExpression) == nil }
                        .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                }
            }
            guard senses.contains(where: { !$0.1.isEmpty }) else { return nil }
        }

        private static func firstTranslation(_ meaning: XMLElement) -> String? {
            let translations = all(in: meaning, where: { classes($0) == ["trans"] }, skipping: ["exg"])
            return translations.map(text).first { !$0.isEmpty }
        }

        private static func abbreviation(_ pos: String) -> String? {
            let pos = pos.lowercased()
            let table: [(String, String)] = [
                ("adverb", "adv."), ("adjective", "adj."), ("pronoun", "pron."), ("noun", "n."), ("verb", "v."),
                ("preposition", "prep."), ("conjunction", "conj."), ("exclamation", "interj."), ("interjection", "interj."),
                ("numeral", "num."), ("number", "num."), ("article", "art."),
            ]
            return table.first { pos.contains($0.0) }?.1
        }

        private static func classes(_ element: XMLElement) -> Set<String> {
            Set((element.attribute(forName: "class")?.stringValue ?? "").split(separator: " ").map(String.init))
        }

        private static func text(_ element: XMLElement) -> String {
            (element.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func first(in root: XMLElement?, where match: (XMLElement) -> Bool) -> XMLElement? {
            guard let root else { return nil }
            for case let child as XMLElement in root.children ?? [] {
                if match(child) { return child }
                if let found = first(in: child, where: match) { return found }
            }
            return nil
        }

        /// 深度优先收集匹配节点；命中后不再进入其子树，遇到 skipping 中的类名整棵子树跳过。
        private static func all(in root: XMLElement, where match: (XMLElement) -> Bool,
                                skipping: Set<String> = []) -> [XMLElement] {
            var found: [XMLElement] = []
            for case let child as XMLElement in root.children ?? [] {
                if !classes(child).isDisjoint(with: skipping) { continue }
                if match(child) { found.append(child) } else { found += all(in: child, where: match, skipping: skipping) }
            }
            return found
        }
    }
}
