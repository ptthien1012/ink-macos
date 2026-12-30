import AppKit
import ApplicationServices
import Carbon

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

func selection(pid: pid_t, pointer: CGPoint?) -> (String, CGRect?)? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var candidates: [AXUIElement] = []
    if let focused = attribute(app, kAXFocusedUIElementAttribute),
       CFGetTypeID(focused) == AXUIElementGetTypeID() {
        candidates.append(focused as! AXUIElement)
    }
    if let pointer {
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(app, Float(pointer.x), Float(pointer.y), &hit) == .success, let hit {
            candidates.append(hit)
        }
    }
    var visited = Set<AXUIElement>()
    for candidate in candidates {
        var element = candidate
        for _ in 0..<20 {
            guard visited.insert(element).inserted else { break }
            guard attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return nil }
            if let found = selectedText(element) { return found }
            if attribute(element, kAXRoleAttribute) as? String == kAXWindowRole { break }
            guard let parent = attribute(element, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = parent as! AXUIElement
        }
    }
    return nil
}

func selectedText(_ element: AXUIElement) -> (String, CGRect?)? {
    let range = attribute(element, kAXSelectedTextRangeAttribute)
    var source = attribute(element, kAXSelectedTextAttribute) as? String
    if source?.isEmpty != false, let range {
        var substring: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                     range, &substring) == .success {
            source = substring as? String
        }
    }
    guard let text = source,
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    var value: CFTypeRef?
    var bounds = CGRect.zero
    if let range,
       AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                  range, &value) == .success,
       let value, CFGetTypeID(value) == AXValueGetTypeID(),
       AXValueGetValue(value as! AXValue, .cgRect, &bounds), !bounds.isEmpty {
        return (text, bounds)
    }
    return (text, nil)
}

@MainActor final class Selection: NSObject {
    static let shared = Selection()
    private let translator = Translator.shared
    private let defaults = UserDefaults.standard
    private let red = NSColor(srgbRed: 220/255, green: 31/255, blue: 58/255, alpha: 1)
    private let black = NSColor(white: 9/255, alpha: 1)
    private let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var statusItem: NSStatusItem?
    private var preferences: InkSettings?
    private var monitor: Any?
    private var hotKey: EventHotKeyRef?
    var shortcutAvailable: Bool { hotKey != nil }
    private var timer: Timer?
    private var query: Task<Void, Never>?
    private var origin: CGPoint?
    private var anchor = CGPoint.zero
    private var selected = ""
    private var expanded = false
    private weak var window: NSWindow?
    private var automatic: Bool { defaults.bool(forKey: "immediate") }
    private var enabled: Bool { !defaults.bool(forKey: "paused") }

    override init() {
        super.init()
        translator.onChange = { [weak self] in
            if let self, self.expanded { self.render() }
        }
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = black
        panel.hasShadow = true
    }

    func start() {
        window = NSApp.windows.first { $0 !== panel && $0.canBecomeKey }
        window?.minSize = NSSize(width: 490, height: 460)
        if let close = window?.standardWindowButton(.closeButton) {
            close.target = self
            close.action = #selector(hide)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.title = "INK"
        item.button?.font = .monospacedSystemFont(ofSize: 13, weight: .heavy)
        let menu = NSMenu()
        registerShortcut()
        let clipboard = shortcutAvailable ? "Translate Clipboard    ⌃⌥⌘T" : "Translate Clipboard"
        for (title, selector) in [(clipboard, #selector(translateClipboard)), ("Open Ink", #selector(show)), ("Settings…", #selector(settings)),
                                  ("Quit Ink", #selector(quit))] {
            let command = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            command.target = self
        }
        item.menu = menu
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let menu = NSApp.mainMenu?.items.first?.submenu {
            let command = menu.items.first { $0.keyEquivalent == "," }
                ?? menu.insertItem(withTitle: "Settings…", action: #selector(settings),
                                   keyEquivalent: ",", at: min(menu.numberOfItems, 2))
            command.target = self
            command.action = #selector(settings)
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { Selection.shared.refresh() }
        }
        if !AXIsProcessTrusted() && enabled && !defaults.bool(forKey: "introduced") {
            defaults.set(true, forKey: "introduced")
            DispatchQueue.main.async { self.settings() }
        }
    }

    @objc private func hide() { window?.orderOut(nil) }
    @objc private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func appChanged(_ note: Notification) { dismiss() }

    func registerShortcut() {
        guard hotKey == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let code = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x494E4B54, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { Selection.shared.translateClipboard() }
            return noErr
        }, 1, &type, nil, nil)
        guard code == noErr else { return }
        RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey | cmdKey),
                            EventHotKeyID(signature: 0x494E4B54, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    @objc private func translateClipboard() {
        dismiss()
        present(NSPasteboard.general.string(forType: .string) ?? "", at: NSEvent.mouseLocation, immediately: true)
    }

    @objc func settings() {
        dismiss()
        if preferences == nil { preferences = InkSettings() }
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }

    func preferencesChanged() {
        dismiss()
        let target = defaults.string(forKey: "target") ?? "Vietnamese"
        if target != translator.target {
            translator.target = target
            translator.reset()
        }
        refresh()
    }

    private func refresh() {
        let trusted = AXIsProcessTrusted()
        statusItem?.button?.title = !enabled ? "INK ‖" : trusted ? "INK" : "INK !"
        statusItem?.button?.toolTip = !enabled ? "Selection paused" : trusted ? "Ink" : "Enable Accessibility in Ink Settings"
        guard enabled && trusted else {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil; dismiss() }
            return
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyUp, .rightMouseDown]) {
            [weak self] event in self?.handle(event)
        }
    }

    private func handle(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            dismiss()
            origin = point
            return
        case .leftMouseUp:
            defer { origin = nil }
            guard let start = origin, event.clickCount > 1 || event.modifierFlags.contains(.shift)
                || hypot(point.x-start.x, point.y-start.y) > 3 else { return }
        case .keyUp:
            if event.keyCode == kVK_ANSI_T && expanded { return }
            let extend = event.modifierFlags.contains(.shift) && [123,124,125,126,115,119].contains(event.keyCode)
            let all = event.modifierFlags.contains(.command) && event.keyCode == 0
            guard extend || all else { dismiss(); return }
        default: dismiss(); return
        }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        query?.cancel()
        let pointer = event.type == .leftMouseUp ? NSScreen.screens.first.map {
            CGPoint(x: point.x, y: $0.frame.maxY - point.y)
        } : nil
        query = Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let found = await Task.detached { selection(pid: pid, pointer: pointer) }.value
            guard !Task.isCancelled, enabled, let (text, bounds) = found,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            var position = point
            if let bounds, let primary = NSScreen.screens.first {
                position = CGPoint(x: bounds.midX, y: primary.frame.maxY - bounds.maxY)
            }
            present(text, at: position, immediately: automatic)
        }
    }

    func present(_ text: String, at point: CGPoint, immediately: Bool) {
        selected = text
        anchor = point
        expanded = false
        if immediately { expand() } else { render() }
    }

    @objc func dismiss() {
        query?.cancel()
        selected = ""
        expanded = false
        panel.orderOut(nil)
    }

    @objc func expand() {
        expanded = true
        translator.translate(selected)
    }

    @objc private func copyResult() { _ = action(4, nil, 0) }

    static func frame(anchor: CGPoint, screen: CGRect, size: CGSize) -> CGRect {
        let below = anchor.y - size.height - 9
        let y = below >= screen.minY ? below : anchor.y + 16
        return CGRect(x: max(screen.minX, min(anchor.x - size.width/2, screen.maxX - size.width)),
                      y: max(screen.minY, min(y, screen.maxY - size.height)), width: size.width, height: size.height)
    }

    private func render() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        let text = translator.result.isEmpty ? translator.status : translator.result
        let width: CGFloat = expanded ? 368 : 44
        let height: CGFloat = expanded ? min(300, max(104, ceil((text as NSString).boundingRect(
            with: CGSize(width: width-32, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: mono]).height) + 68)) : 32
        let frame = Self.frame(anchor: anchor, screen: screen.visibleFrame.insetBy(dx: 6, dy: 6),
                               size: CGSize(width: width, height: height))
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.borderColor = red.cgColor
        root.layer?.borderWidth = 1
        func button(_ label: String, _ x: CGFloat, _ w: CGFloat, _ selector: Selector, filled: Bool = false) {
            let b = NSButton(title: label, target: self, action: selector)
            b.frame = CGRect(x: x, y: height-32, width: w, height: 32)
            b.isBordered = false
            b.font = .monospacedSystemFont(ofSize: 13, weight: .bold)
            b.contentTintColor = filled ? black : .white
            b.wantsLayer = true
            b.layer?.backgroundColor = (filled ? red : black).cgColor
            root.addSubview(b)
        }
        button("INK", 0, 44, #selector(expand), filled: true)
        if expanded {
            let title = NSTextField(labelWithString: translator.target)
            title.frame = CGRect(x: 54, y: height-25, width: 182, height: 19)
            title.textColor = .white
            title.font = mono
            root.addSubview(title)
            if !translator.result.isEmpty {
                button(translator.status == "Copied" ? "copied" : "copy", 244, 64, #selector(copyResult))
            }
            button("×", 324, 40, #selector(dismiss))
            let scroll = NSScrollView(frame: CGRect(x: 12, y: 10, width: width-24, height: height-52))
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            let content = NSTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
            content.isEditable = false
            content.drawsBackground = false
            content.font = mono
            content.textColor = .white
            content.string = text
            content.isVerticallyResizable = true
            content.textContainer?.widthTracksTextView = true
            content.sizeToFit()
            scroll.documentView = content
            root.addSubview(scroll)
        }
        panel.setFrame(frame, display: false)
        panel.contentView = root
        panel.orderFrontRegardless()
    }
}
