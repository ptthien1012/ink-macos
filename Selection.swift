import AppKit
import ApplicationServices
import Carbon
import SwiftUI

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    guard !Task.isCancelled else { return nil }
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
    let checkedFocus = candidates.first
    if let focused = checkedFocus {
        AXUIElementSetMessagingTimeout(focused, 0.25)
        guard attribute(focused, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return nil }
        if let found = selectedText(focused) { return found }
    }
    if let pointer, !Task.isCancelled {
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(app, Float(pointer.x), Float(pointer.y), &hit) == .success, let hit {
            candidates.append(hit)
        }
    }
    var visited = Set<AXUIElement>()
    for candidate in candidates {
        var element = candidate
        for _ in 0..<20 {
            guard !Task.isCancelled, visited.insert(element).inserted else { break }
            if element != checkedFocus {
                AXUIElementSetMessagingTimeout(element, 0.25)
                guard attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return nil }
                if let found = selectedText(element) { return found }
            }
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
    if source?.isEmpty != false, let range, !Task.isCancelled {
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
    if let range, !Task.isCancelled,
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
    private var translationView: NSView?
    var showingSettings: Bool { translationView != nil }
    private weak var previousResponder: NSResponder?
    private var monitor: Any?
    private var hotKey: EventHotKeyRef?
    var shortcutAvailable: Bool { hotKey != nil }
    private var timer: Timer?
    private var query: Task<Void, Never>?
    private var origin: CGPoint?
    private var anchor = CGPoint.zero
    private var selectionRect: CGRect?
    private var selectionScreen: NSScreen?
    private var resultScroll: NSScrollView?
    private var copyButton: NSButton?
    private var resultTitle: NSTextField?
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

    @objc private func hide() {
        closeSettings()
        window?.orderOut(nil)
    }
    @objc private func show() {
        closeSettings()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func appChanged(_ note: Notification) {
        if panel.isVisible || query != nil { dismiss() }
    }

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
        guard let window, let content = window.contentView else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard !showingSettings else { return }
        previousResponder = window.firstResponder
        let host = NSHostingView(rootView: PreferencesView { [weak self] in self?.closeSettings() })
        host.sizingOptions = []
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        translationView = content
        window.contentView = host
        window.makeFirstResponder(host)
    }

    func closeSettings() {
        guard let translationView else { return }
        window?.contentView = translationView
        self.translationView = nil
        window?.makeFirstResponder(previousResponder)
        previousResponder = nil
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
            let lookup = Task.detached { selection(pid: pid, pointer: pointer) }
            let found = await withTaskCancellationHandler {
                await lookup.value
            } onCancel: {
                lookup.cancel()
            }
            guard !Task.isCancelled, enabled, let (text, bounds) = found,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            var position = point
            var rect: CGRect?
            var display: NSScreen?
            if let bounds, let primary = NSScreen.screens.first {
                let converted = CGRect(x: bounds.minX, y: primary.frame.maxY - bounds.maxY,
                                       width: bounds.width, height: bounds.height)
                let screen = NSScreen.screens.first { $0.frame.contains(point) && $0.frame.intersects(converted) }
                    ?? NSScreen.screens.max { lhs, rhs in
                        func area(_ frame: CGRect) -> CGFloat {
                            let hit = frame.intersection(converted)
                            return hit.width * hit.height
                        }
                        return area(lhs.frame) < area(rhs.frame)
                    }
                if let screen, screen.frame.intersects(converted) {
                    let visible = converted.intersection(screen.frame)
                    rect = visible
                    display = screen
                    position = CGPoint(x: pointer == nil ? visible.midX : min(visible.maxX - 0.5, max(visible.minX, point.x)),
                                       y: visible.midY)
                }
            }
            present(text, at: position, immediately: automatic, bounds: rect, screen: display)
        }
    }

    func present(_ text: String, at point: CGPoint, immediately: Bool, bounds: CGRect? = nil, screen: NSScreen? = nil) {
        selected = text
        anchor = point
        selectionRect = bounds
        selectionScreen = screen
        expanded = false
        if immediately { expand() } else { render() }
    }

    @objc func dismiss() {
        query?.cancel()
        query = nil
        selected = ""
        selectionRect = nil
        selectionScreen = nil
        expanded = false
        panel.orderOut(nil)
    }

    @objc func expand() {
        expanded = true
        translator.translate(selected)
    }

    @objc private func copyResult() { _ = action(4, nil, 0) }

    static func frame(anchor: CGPoint, screen: CGRect, size: CGSize, bounds: CGRect? = nil) -> CGRect {
        let bottom = (bounds?.minY ?? anchor.y) - 9
        let top = (bounds?.maxY ?? anchor.y) + (bounds == nil ? 16 : 9)
        let below = bottom - screen.minY
        let above = screen.maxY - top
        let height = min(size.height, max(84, floor(max(below, above))))
        let y = below >= height || below >= above ? bottom - height : top
        return CGRect(x: max(screen.minX, min((anchor.x - size.width/2).rounded(), screen.maxX - size.width)),
                      y: max(screen.minY, min(y.rounded(), screen.maxY - height)), width: size.width, height: height)
    }

    private func render() {
        guard let screen = NSScreen.screens.first(where: { $0 === selectionScreen })
                ?? NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main else { return }
        let text = translator.result.isEmpty ? translator.status : translator.result
        let width: CGFloat = expanded ? 368 : 44
        let desired: CGFloat = expanded ? min(300, max(104, ceil((text as NSString).boundingRect(
            with: CGSize(width: width-32, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: mono]).height) + 68)) : 32
        let frame = Self.frame(anchor: anchor, screen: screen.visibleFrame.insetBy(dx: 6, dy: 6),
                               size: CGSize(width: width, height: desired), bounds: selectionRect)
        let height = frame.height
        if expanded, panel.isVisible, let scroll = resultScroll, let content = scroll.documentView as? NSTextView {
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            resultTitle?.stringValue = translator.target
            resultTitle?.toolTip = translator.target
            copyButton?.isHidden = translator.result.isEmpty
            copyButton?.title = translator.status == "Copied" ? "copied" : "copy"
            if content.string != text {
                content.string = text
                content.sizeToFit()
                content.scrollToBeginningOfDocument(nil)
            }
            return
        }
        resultScroll = nil
        resultTitle = nil
        copyButton = nil
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.borderColor = red.cgColor
        root.layer?.borderWidth = 1
        func button(_ label: String, _ x: CGFloat, _ w: CGFloat, _ selector: Selector, filled: Bool = false) {
            let b = NSButton(title: label, target: self, action: selector)
            b.frame = CGRect(x: x, y: height-32, width: w, height: 32)
            b.autoresizingMask = [.minYMargin]
            if selector == #selector(copyResult) { copyButton = b }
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
            title.frame = CGRect(x: 50, y: height-25, width: 194, height: 19)
            title.textColor = .white
            title.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            title.lineBreakMode = .byTruncatingTail
            title.toolTip = translator.target
            title.autoresizingMask = [.minYMargin]
            resultTitle = title
            root.addSubview(title)
            button("copy", 244, 64, #selector(copyResult))
            copyButton?.isHidden = translator.result.isEmpty
            button("×", 324, 40, #selector(dismiss))
            let scroll = NSScrollView(frame: CGRect(x: 12, y: 10, width: width-24, height: height-52))
            scroll.drawsBackground = false
            scroll.autoresizingMask = [.height]
            resultScroll = scroll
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
        let fade = (!panel.isVisible || panel.frame.width != width)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: false)
        if fade { root.alphaValue = 0 }
        panel.contentView = root
        panel.orderFrontRegardless()
        if fade {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.13
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                root.animator().alphaValue = 1
            }
        }
    }
}
