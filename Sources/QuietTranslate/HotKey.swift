import Carbon.HIToolbox

/// Carbon 全局快捷键：无需额外权限，注册冲突时返回失败。
final class HotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var installed = false
    private static var nextID: UInt32 = 1
    private var ref: EventHotKeyRef?
    private var id: UInt32?

    static func isSystemShortcut(_ binding: HotKeyBinding) -> Bool {
        var values: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&values) == noErr,
              let shortcuts = values?.takeRetainedValue() as? [[String: Any]] else { return false }
        return shortcuts.contains {
            $0["kHISymbolicHotKeyEnabled"] as? Bool == true &&
            $0["kHISymbolicHotKeyCode"] as? Int == binding.keyCode &&
            $0["kHISymbolicHotKeyModifiers"] as? Int == binding.modifiers
        }
    }

    @discardableResult
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        if !Self.installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, ev, _ in
                var hk = EventHotKeyID()
                guard GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hk) == noErr,
                      hk.signature == 0x5154_5254 else { return OSStatus(eventNotHandledErr) }
                let id = hk.id
                DispatchQueue.main.async { HotKey.handlers[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            guard status == noErr else { return nil }
            Self.installed = true
        }
        let id = Self.nextID; Self.nextID += 1
        let st = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x5154_5254, id: id),
                                     GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard st == noErr else { return nil }
        self.id = id
        Self.handlers[id] = action
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        if let id { Self.handlers.removeValue(forKey: id); self.id = nil }
    }

    deinit { unregister() }
}
