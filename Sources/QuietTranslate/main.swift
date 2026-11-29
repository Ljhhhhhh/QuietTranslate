import AppKit
import ApplicationServices
import SwiftUI
import Carbon.HIToolbox
import Sparkle

/// 浮层：不激活应用，因此不抢原应用键盘焦点。
final class FloatPanel: NSPanel {
    var keyable = false
    private var dismissal: UUID?
    var isPresented: Bool { isVisible && dismissal == nil }
    override var canBecomeKey: Bool { keyable }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, styleMask.contains(.nonactivatingPanel), !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    func present(makeKey: Bool = false) {
        let entering = !isPresented
        dismissal = nil
        ignoresMouseEvents = false
        let animated = entering && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = animated ? 0 : 1
        if makeKey { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                animator().alphaValue = 1
            }
            // 进场内容上移 4pt；只动内容层，窗口位置不变，避免与透镜高度自适应互相覆盖。
            if let view = contentView {
                view.wantsLayer = true
                let rise = CABasicAnimation(keyPath: "transform.translation.y")
                rise.fromValue = -4
                rise.toValue = 0
                rise.duration = 0.15
                rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
                view.layer?.add(rise, forKey: "rise")
            }
        }
    }

    func dismiss() {
        guard isPresented else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            orderOut(nil)
            return
        }
        let id = UUID()
        dismissal = id
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.dismissal == id else { return }
                self.orderOut(nil)
                self.dismissal = nil
            }
        }
    }

    func isInteracting(at point: NSPoint) -> Bool {
        frame.insetBy(dx: -8, dy: -8).contains(point)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let selModel = TranslationModel()
    let inModel = TranslationModel()
    var selPanel: FloatPanel?
    var inPanel: FloatPanel?
    var settingsWindow: NSWindow?
    var statusItem: NSStatusItem!
    private var hotKeys: [HotKeyBinding: HotKey] = [:]
    private var captureRegisteredHotKey: ((HotKeyBinding) -> Void)?
    var prevApp: NSRunningApplication?
    private var prevSelectionApp: NSRunningApplication?
    private var selectionSourceApp: NSRunningApplication?
    private var selectionExpanded = false
    private var selectionAboveAnchor = false
    private var selectionHeight: CGFloat = 104
    var outsideMonitor: Any?
    var localPanelMonitor: Any?
    private var selectionEscapeTap: CFMachPort?
    private var selectionEscapePressed = false
    var selectionTask: Task<Void, Never>?
    var selectionRequestID: UUID?
    // 输入窗口高度随内容变化，只记住左上角，避免旧版保存的尺寸被沿用。
    private let inputTopLeftKey = "QuietTranslate.InputTopLeft"
    private static let workbenchWidth: CGFloat = 600
    private static let workbenchHeights: ClosedRange<CGFloat> = 150...480
    let updaterController = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if inPanel?.isPresented != true { inputAction() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopWatchingSelectionEscape()
        saveInputPosition()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 菜单栏应用默认没有主菜单，需要 Edit 菜单才能在输入窗口使用 ⌘C/⌘V/⌘A/⌘Z。
        let main = NSMenu(), editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        for (t, a, k) in [("撤销", Selector(("undo:")), "z"), ("剪切", #selector(NSText.cut(_:)), "x"),
                          ("拷贝", #selector(NSText.copy(_:)), "c"), ("粘贴", #selector(NSText.paste(_:)), "v"),
                          ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: t, action: a, keyEquivalent: k)
        }
        editItem.submenu = edit; main.addItem(editItem); NSApp.mainMenu = main
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = BrandIcon.image(size: 18, monochrome: true)
        let menu = NSMenu()
        for (t, a) in [("划词翻译", #selector(selectionAction)), ("输入翻译", #selector(inputAction)),
                       ("设置…", #selector(openSettings))] {
            menu.addItem(withTitle: t, action: a, keyEquivalent: "").target = self
        }
        let appearanceItem = NSMenuItem(title: "外观", action: nil, keyEquivalent: "")
        let appearanceMenu = NSMenu(title: "外观")
        for mode in AppearanceMode.allCases {
            let item = appearanceMenu.addItem(withTitle: mode.label, action: #selector(setAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
        }
        appearanceItem.submenu = appearanceMenu
        menu.addItem(appearanceItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "检查更新…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                     keyEquivalent: "").target = updaterController
        menu.addItem(withTitle: "自动检查更新", action: #selector(toggleAutomaticUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        updaterController.startUpdater()

        let general = Settings.general
        for binding in [general.selectionHotKey, general.inputHotKey] where hotKeys[binding] == nil {
            hotKeys[binding] = registerHotKey(binding)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(generalSettingsChanged),
                                               name: .quietTranslateSettingsDidChange, object: nil)
        generalSettingsChanged()
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let location = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self else { return }
                if let panel = self.selPanel, panel.isPresented, !self.selModel.isPinned,
                   !panel.isInteracting(at: location) { self.closeSelection(restoreFocus: false) }
                if let panel = self.inPanel, panel.isPresented, !self.inModel.isPinned,
                   !panel.isInteracting(at: location) { self.closeInput(restoreFocus: false) }
            }
        }
        localPanelMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                return self.handlePanelKey(event) ? nil : event
            }
            if let window = event.window,
               window === self.settingsWindow || window === self.selPanel || window === self.inPanel {
                let location = NSEvent.mouseLocation
                if let panel = self.selPanel, panel.isPresented, window !== panel, !self.selModel.isPinned,
                   !panel.isInteracting(at: location) {
                    self.closeSelection(restoreFocus: false)
                }
                if let panel = self.inPanel, panel.isPresented, window !== panel, !self.inModel.isPinned,
                   !panel.isInteracting(at: location) {
                    self.closeInput(restoreFocus: false)
                }
            }
            return event
        }
        _ = requireConfiguration()
    }

    private func registerHotKey(_ binding: HotKeyBinding) -> HotKey? {
        guard binding.isValid, !HotKey.isSystemShortcut(binding) else { return nil }
        return HotKey(keyCode: binding.keyCode, modifiers: binding.modifiers) { [weak self] in
            guard let self else { return }
            if let capture = self.captureRegisteredHotKey {
                capture(binding)
            } else if binding == Settings.general.selectionHotKey {
                self.selectionAction()
            } else if binding == Settings.general.inputHotKey {
                self.inputAction()
            }
        }
    }

    private func applyHotKeys(selection: HotKeyBinding, input: HotKeyBinding) -> String? {
        guard selection != input else { return "两个翻译入口需要不同的快捷键。" }
        var replacements: [HotKeyBinding: HotKey] = [:]
        for binding in [selection, input] {
            if let registered = hotKeys[binding] {
                replacements[binding] = registered
            } else {
                if HotKey.isSystemShortcut(binding) { return "\(binding.displayString) 已被系统占用，请换一个组合。" }
                guard let registered = registerHotKey(binding) else {
                    return "无法注册 \(binding.displayString)，可能已被其他应用占用。"
                }
                replacements[binding] = registered
            }
        }
        hotKeys = replacements
        var preferences = Settings.general
        preferences.selectionHotKey = selection
        preferences.inputHotKey = input
        Settings.saveGeneral(preferences)
        return nil
    }

    @objc private func generalSettingsChanged() {
        let general = Settings.general
        let entries: [(Selector, String, HotKeyBinding)] = [
            (#selector(selectionAction), "划词翻译", general.selectionHotKey),
            (#selector(inputAction), "输入翻译", general.inputHotKey)
        ]
        for (action, title, binding) in entries {
            let shortcut = hotKeys[binding] == nil ? "" : "  \(binding.displayString)"
            statusItem.menu?.items.first { $0.action == action }?.title = title + shortcut
        }
        NSApp.appearance = general.appearance.nsAppearance
        if !general.onlinePhoneticsEnabled {
            selModel.stopOnlinePhonetics()
            inModel.stopOnlinePhonetics()
        }
    }

    private func handlePanelKey(_ event: NSEvent) -> Bool {
        guard let panel = event.window as? FloatPanel, panel.isKeyWindow, panel.isPresented,
              !((panel.firstResponder as? NSTextInputClient)?.hasMarkedText() ?? false) else { return false }
        let isSelection = panel === selPanel
        guard isSelection || panel === inPanel else { return false }
        let isWorkbench = !isSelection || selectionExpanded
        let model = isSelection ? selModel : inModel
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        let code = Int(event.keyCode)

        func close() { if isSelection { closeSelection() } else { closeInput() } }

        if modifiers.isEmpty && code == kVK_Escape {
            if !event.isARepeat { close() }
        } else if modifiers == .command && (code == kVK_Return || code == kVK_ANSI_KeypadEnter) {
            if !event.isARepeat {
                if model.hasCopyableOutput {
                    if model.copySelected() { close() }
                } else if isWorkbench, !model.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          model.source.count <= Settings.maxInput {
                    model.translate(using: model.selectedEngineID)
                }
            }
        } else if modifiers == [.command, .shift] && key == "c" {
            if !event.isARepeat { model.copySelected() }
        } else if modifiers == .command && key == "e" {
            if !event.isARepeat {
                if isWorkbench { model.swapTranslationToSource() } else { expandSelection() }
            }
        } else if modifiers == .command, let key, let number = Int(key), (1...9).contains(number) {
            if !event.isARepeat, model.results.indices.contains(number - 1) {
                model.selectEngine(model.results[number - 1].id)
            }
        } else if modifiers == .shift, code == kVK_Tab, model.results.count > 1 {
            let index = model.results.firstIndex { $0.id == model.selectedEngineID } ?? 0
            if !event.isARepeat { model.selectEngine(model.results[(index + 1) % model.results.count].id) }
        } else if key == "s" && (modifiers == .option || modifiers == [.option, .shift]) {
            if !event.isARepeat {
                if modifiers == .option {
                    model.speech.toggle(text: model.source, target: .source,
                                        language: Phonetics.supports(model.source) ? "en-US" : nil)
                } else if let result = model.selectedResult, result.phase == .done {
                    model.speech.toggle(text: result.output, target: .translation, language: model.outputSpeechLanguage)
                }
            }
        } else {
            return false
        }
        return true
    }

    private func requireConfiguration() -> Bool {
        guard let preferences = try? Settings.loadEngines(), !preferences.engines.isEmpty else {
            openSettings()
            return false
        }
        return true
    }

    @objc func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        updaterController.updater.automaticallyChecksForUpdates.toggle()
    }

    @objc private func setAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = AppearanceMode(rawValue: raw) else { return }
        var preferences = Settings.general
        guard preferences.appearance != mode else { return }
        preferences.appearance = mode
        Settings.saveGeneral(preferences)
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleAutomaticUpdates) {
            menuItem.state = updaterController.updater.automaticallyChecksForUpdates ? .on : .off
        } else if menuItem.action == #selector(setAppearance(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == Settings.general.appearance.rawValue ? .on : .off
        }
        return true
    }

    // MARK: 划词
    @objc func selectionAction() {
        let isOpen = selPanel?.isPresented == true
        if !isOpen && selectionRequestID != nil {
            closeSelection()
            return
        }
        runSelection(dismissIfUnchanged: isOpen && !selModel.isPinned)
    }

    func runSelection(dismissIfUnchanged: Bool = false) {
        guard requireConfiguration() else { return }
        let previousTask = selectionTask
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        previousTask?.cancel()
        let id = UUID()
        selectionRequestID = id
        selectionTask = Task {
            await previousTask?.value
            defer {
                if selectionRequestID == id { selectionRequestID = nil; selectionTask = nil }
            }
            do {
                try Task.checkCancellation()
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return }
                let (text, rect) = try await Selection.read()
                try Task.checkCancellation()
                guard selectionRequestID == id else { return }
                if dismissIfUnchanged, !selModel.isPinned,
                   text.trimmingCharacters(in: .whitespacesAndNewlines) ==
                   selModel.source.trimmingCharacters(in: .whitespacesAndNewlines) {
                    closeSelection()
                    return
                }
                selModel.source = text
                selModel.translate()
                showSelection(near: rect, sourcePID: sourcePID)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, selectionRequestID == id else { return }
                if dismissIfUnchanged && !selModel.isPinned {
                    closeSelection()
                    return
                }
                selModel.source = ""
                selModel.fail(error.localizedDescription)
                showSelection(near: nil, sourcePID: sourcePID)
            }
        }
    }

    func showSelection(near rect: NSRect?, sourcePID: pid_t?) {
        if let sourcePID { selectionSourceApp = NSRunningApplication(processIdentifier: sourcePID) }
        if selPanel == nil {
            let p = FloatPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 104),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isMovableByWindowBackground = false
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.hidesOnDeactivate = false
            p.keyable = true
            p.becomesKeyOnlyIfNeeded = true
            selPanel = p
        }
        guard let p = selPanel else { return }
        if !p.isPresented {
            selectionHeight = 104
            p.styleMask.remove(.resizable)
            p.contentMinSize = NSSize(width: 380, height: 104)
            p.becomesKeyOnlyIfNeeded = true
            let host = NSHostingView(rootView: SelectionLensView(
                m: selModel, close: { [weak self] in self?.closeSelection() },
                expand: { [weak self] in self?.expandSelection() },
                openSettings: { [weak self] in self?.openSettings() },
                openAccessibility: { Self.openAccessibilitySettings() },
                heightChanged: { [weak self] in self?.resizeSelection(to: $0) }))
            host.sizingOptions = []
            p.contentView = host
        }
        if !p.isPresented || !selModel.isPinned {
            let mouse = NSEvent.mouseLocation
            let anchor = rect?.origin ?? mouse
            let size = selectionExpanded ? p.frame.size : NSSize(width: 380, height: selectionHeight)
            let visible = screen(at: anchor)?.visibleFrame ?? .zero
            let below = rect.map { $0.minY - 8 } ?? mouse.y - 8
            let above = rect.map { $0.maxY + 8 } ?? mouse.y + 12
            selectionAboveAnchor = below - size.height < visible.minY + 8
            let origin = NSPoint(x: anchor.x, y: selectionAboveAnchor ? above : below - size.height)
            p.setFrame(NSRect(origin: boundedOrigin(origin, size: size, anchor: anchor), size: size), display: true)
        }
        p.present()
        if !selectionExpanded { watchSelectionEscape(sourcePID: sourcePID) }
    }

    private func resizeSelection(to measuredHeight: CGFloat) {
        guard let panel = selPanel, panel.isPresented, !selectionExpanded else { return }
        let frame = panel.frame
        let anchor = NSPoint(x: frame.midX, y: frame.midY)
        let visible = screen(at: anchor)?.visibleFrame
        let limit = visible.map { selModel.isPinned ? $0.maxY - frame.minY - 8 : $0.height - 16 } ?? 420
        let height = max(104, min(420, limit, ceil(measuredHeight)))
        selectionHeight = height
        guard frame.height != height else { return }
        let size = NSSize(width: frame.width, height: height)
        let preferredY = selectionAboveAnchor ? frame.minY : frame.maxY - height
        let origin = selModel.isPinned ? frame.origin : boundedOrigin(
            NSPoint(x: frame.minX, y: preferredY), size: size, anchor: anchor)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
    }

    /// 工作台高度随内容变化：顶部固定，向下伸缩，且不越出屏幕可见区。
    private func resizeWorkbench(_ panel: FloatPanel?, to measured: CGFloat) {
        guard let panel else { return }
        let frame = panel.frame
        let visible = screen(at: NSPoint(x: frame.midX, y: frame.midY))?.visibleFrame
        let limit = min(Self.workbenchHeights.upperBound, (visible?.height ?? 480) - 16)
        let height = max(Self.workbenchHeights.lowerBound, min(limit, ceil(measured)))
        guard abs(frame.height - height) > 0.5 || frame.width != Self.workbenchWidth else { return }
        var next = NSRect(x: frame.minX, y: frame.maxY - height, width: Self.workbenchWidth, height: height)
        if let visible { next.origin.y = max(visible.minY + 8, next.origin.y) }
        panel.setFrame(next, display: true)
        panel.invalidateShadow()
    }

    private func saveInputPosition() {
        guard let frame = inPanel?.frame else { return }
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: frame.minX, y: frame.maxY)), forKey: inputTopLeftKey)
    }

    /// 恢复上次的左上角；屏幕配置变化导致位置不可见时返回 false，由调用方居中。
    private func restoreInputPosition(_ panel: FloatPanel) -> Bool {
        guard let saved = UserDefaults.standard.string(forKey: inputTopLeftKey) else { return false }
        let topLeft = NSPointFromString(saved)
        guard NSScreen.screens.contains(where: { $0.visibleFrame.contains(NSPoint(x: topLeft.x + 40, y: topLeft.y - 40)) })
        else { return false }
        panel.setFrameOrigin(NSPoint(x: topLeft.x, y: topLeft.y - panel.frame.height))
        return true
    }

    private func expandSelection() {
        guard let panel = selPanel, panel.isPresented, !selectionExpanded else { return }
        let sourceApp = NSWorkspace.shared.frontmostApplication
        prevSelectionApp = sourceApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? selectionSourceApp : sourceApp
        selectionExpanded = true
        if selModel.source.isEmpty { selModel.reset(preservingPin: true) }
        stopWatchingSelectionEscape()
        closeInput(restoreFocus: false)
        panel.becomesKeyOnlyIfNeeded = false
        panel.styleMask.remove(.resizable)
        panel.contentMinSize = NSSize(width: Self.workbenchWidth, height: Self.workbenchHeights.lowerBound)
        let frame = panel.frame, size = NSSize(width: Self.workbenchWidth, height: 172)
        let origin = boundedOrigin(NSPoint(x: frame.minX, y: frame.maxY - size.height), size: size,
                                   anchor: NSPoint(x: frame.midX, y: frame.midY))
        let host = NSHostingView(rootView: InputWorkbenchView(
            m: selModel, close: { [weak self] in self?.closeSelection() },
            openSettings: { [weak self] in self?.openSettings() },
            heightChanged: { [weak self] in self?.resizeWorkbench(self?.selPanel, to: $0) }))
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
        focusInput(panel)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    private func watchSelectionEscape(sourcePID: pid_t?) {
        stopWatchingSelectionEscape()
        guard let sourcePID, sourcePID != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID,
              AXIsProcessTrusted() else { return }
        let events: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreateForPid(pid: sourcePID, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: events, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { delegate.handleSelectionEscape(type: type, event: event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        selectionEscapeTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func handleSelectionEscape(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let tap = selectionEscapeTap else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            selectionEscapePressed = false
            if type == .tapDisabledByTimeout { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                selectionEscapePressed = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
            }
            return selectionEscapePressed ? nil : Unmanaged.passUnretained(event)
        }
        guard type == .keyUp, selectionEscapePressed else { return Unmanaged.passUnretained(event) }
        selectionEscapePressed = false
        // 等到松键再移除拦截，避免长按产生的重复按键传给取词应用。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectionEscapeTap === tap else { return }
            self.closeSelection()
        }
        return nil
    }

    private func stopWatchingSelectionEscape() {
        if let selectionEscapeTap { CFMachPortInvalidate(selectionEscapeTap) }
        selectionEscapeTap = nil
        selectionEscapePressed = false
    }

    func closeSelection(restoreFocus: Bool = true) {
        let restoreApp = restoreFocus && selectionExpanded && NSApp.isActive ? prevSelectionApp : nil
        stopWatchingSelectionEscape()
        selectionRequestID = nil
        selectionTask?.cancel()
        selModel.cancel()
        selPanel?.makeFirstResponder(nil)
        selPanel?.dismiss()
        selModel.source = ""
        selModel.direction = .auto
        selModel.style = .standard
        selModel.isPinned = false
        restoreApp?.activate()
        selectionExpanded = false
        prevSelectionApp = nil
        selectionSourceApp = nil
    }

    private func screen(at location: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main
    }

    private func boundedOrigin(_ origin: NSPoint, size: NSSize, anchor: NSPoint) -> NSPoint {
        guard let visible = screen(at: anchor)?.visibleFrame else { return origin }
        return NSPoint(x: max(visible.minX + 8, min(origin.x, visible.maxX - size.width - 8)),
                       y: max(visible.minY + 8, min(origin.y, visible.maxY - size.height - 8)))
    }

    // MARK: 输入
    @objc func inputAction() {
        guard requireConfiguration() else { return }
        if selectionExpanded, let panel = selPanel, panel.isPresented {
            if selModel.isPinned { focusInput(panel) } else { closeSelection() }
            return
        }
        if inPanel?.isPresented == true {
            if inModel.isPinned {
                NSApp.activate(ignoringOtherApps: true)
                inPanel?.present(makeKey: true)
            } else { closeInput() }
            return
        }
        if !selModel.isPinned { closeSelection(restoreFocus: false) }
        inModel.reset()
        prevApp = NSWorkspace.shared.frontmostApplication
        var shouldCenter = false
        if inPanel == nil {
            let p = FloatPanel(contentRect: NSRect(x: 0, y: 0, width: Self.workbenchWidth, height: 172),
                               styleMask: [.borderless], backing: .buffered, defer: false)
            p.isMovableByWindowBackground = false
            p.keyable = true
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.hidesOnDeactivate = false
            shouldCenter = !restoreInputPosition(p)
            let host = NSHostingView(rootView: InputWorkbenchView(
                m: inModel, close: { [weak self] in self?.closeInput() },
                openSettings: { [weak self] in self?.openSettings() },
                heightChanged: { [weak self] in self?.resizeWorkbench(self?.inPanel, to: $0) }))
            host.sizingOptions = []
            p.contentView = host
            inPanel = p
        }
        guard let p = inPanel else { return }
        if shouldCenter, let screen = screen(at: NSEvent.mouseLocation) {
            let size = p.frame.size
            let v = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: v.midX - size.width / 2, y: v.midY + v.height * 0.1 - size.height / 2))
        }
        focusInput(p)
    }

    private func focusInput(_ p: FloatPanel) {
        p.contentView?.layoutSubtreeIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        p.present(makeKey: true)
        p.makeFirstResponder(p.initialFirstResponder)
        DispatchQueue.main.async { [weak p] in
            guard let p, p.isPresented, p.isKeyWindow, NSApp.isActive else { return }
            p.contentView?.layoutSubtreeIfNeeded()
            p.makeFirstResponder(p.initialFirstResponder)
        }
    }

    func closeInput(restoreFocus: Bool = true) {
        let restoreApp = restoreFocus && NSApp.isActive ? prevApp : nil
        inModel.cancel()
        inPanel?.makeFirstResponder(nil)
        saveInputPosition()
        inPanel?.dismiss()
        inModel.source = ""
        // 只有当前台仍是本应用时才恢复原应用，避免抢走用户新切换的焦点。
        restoreApp?.activate()
        prevApp = nil
        inModel.isPinned = false
    }

    // MARK: 设置
    @objc func openSettings() {
        closeSelection(restoreFocus: false)
        closeInput(restoreFocus: false)
        if settingsWindow == nil {
            let view = SettingsView(
                applyHotKeys: { [weak self] in self?.applyHotKeys(selection: $0, input: $1) },
                isHotKeyRegistered: { [weak self] in self?.hotKeys[$0] != nil },
                captureRegisteredHotKey: { [weak self] in self?.captureRegisteredHotKey = $0 },
                openAccessibility: { Self.openAccessibilitySettings() })
            let size = NSSize(width: 660, height: 540)
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "QuietTranslate 设置"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            w.contentView = host
            w.setFrame(NSRect(origin: .zero, size: size), display: false)
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
