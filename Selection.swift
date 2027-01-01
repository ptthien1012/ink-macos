import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import QuartzCore

// A narrow channel outside the text area. Keep the BLOOD window's input
// handling and the popup's selection/scrolling independent of the animation.
private struct TranslationFlow: View {
    @State private var start = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { tick in
            let seconds = tick.date.timeIntervalSince(start)
            Canvas { context, size in
                let width = size.width
                let h = size.height
                for lane in 0..<2 {
                    let phase = seconds / 1.55 + Double(lane) * 0.5
                    let head = (phase - floor(phase)) * (width + 170) - 10
                    let y = h * 0.55
                    var wave = Path()
                    wave.move(to: CGPoint(x: head - 158, y: y))
                    wave.addCurve(to: CGPoint(x: head, y: y),
                        control1: CGPoint(x: head - 78, y: y + h * 0.65),
                        control2: CGPoint(x: head - 40, y: -h * 0.55))
                    wave.addCurve(to: CGPoint(x: head - 158, y: y),
                        control1: CGPoint(x: head - 18, y: h * 1.3),
                        control2: CGPoint(x: head - 76, y: y))
                    context.fill(wave, with: .linearGradient(
                        Gradient(colors: [.clear, Color(red: 0.77, green: 0.03, blue: 0.16), .red]),
                        startPoint: CGPoint(x: head - 158, y: y), endPoint: CGPoint(x: head, y: y)))
                    for j in 0..<3 {
                        let x = head + 4 + Double(j) * 7
                        let dy = sin(seconds * 8 + Double(j)) * h * 0.19
                        let side = CGFloat(4 - j)
                        context.fill(Path(CGRect(x: x, y: y + dy - side / 2, width: side, height: side)),
                                     with: .color(.red.opacity(1 - Double(j) * 0.24)))
                    }
                }
            }
        }.clipped().accessibilityHidden(true)
    }
}

private final class FlowView: NSHostingView<TranslationFlow> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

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
    private var black: NSColor { defaults.bool(forKey: "lightMode") ? .white : NSColor(white: 9/255, alpha: 1) }
    private var foreground: NSColor { defaults.bool(forKey: "lightMode") ? .black : .white }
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
    private weak var inkFlow: CALayer?
    private weak var translationFlow: FlowView?
    private var openingFrom: CGRect?
    private weak var openingMask: CALayer?
    private var selected = ""
    private var expanded = false
    private weak var window: NSWindow?
    private var automatic: Bool { defaults.bool(forKey: "immediate") }
    private var enabled: Bool { !defaults.bool(forKey: "paused") }

    override init() {
        super.init()
        translator.onChange = { [weak self] in
            guard let self else { return }
            if self.expanded { self.render() }
            self.updateFlow()
        }
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
    }

    func start() {
        guard statusItem == nil else { return }
        #if canImport(Sparkle)
        InkUpdates.shared.start()
        #endif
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
        if Self.needsGuide(enabled: enabled, trusted: AXIsProcessTrusted(),
                           skippedBuild: defaults.string(forKey: "skipSetupBuild")) {
            DispatchQueue.main.async { self.openPreferences(guide: true) }
        }
    }

    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev" }
    static func needsGuide(enabled: Bool, trusted: Bool, skippedBuild: String?) -> Bool {
        enabled && !trusted && skippedBuild != build
    }

    @objc private func hide() {
        closeSettings()
        translationFlow?.removeFromSuperview()
        window?.orderOut(nil)
    }
    @objc private func show() {
        closeSettings()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        updateFlow()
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
        openPreferences(guide: false)
    }

    func openPreferences(guide: Bool) {
        dismiss()
        guard let window, let content = window.contentView else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        guard !showingSettings else { return }
        previousResponder = window.firstResponder
        let host = NSHostingView(rootView: PreferencesView(showGuide: guide) { [weak self] in self?.closeSettings() })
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
        updateFlow()
    }

    func revealSetup() {
        guard showingSettings, window?.isVisible == true else { return }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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
        if immediately {
            expanded = true
            translator.translate(selected)
        } else { render() }
    }

    @objc func dismiss() {
        translationFlow?.removeFromSuperview()
        openingMask?.removeAllAnimations()
        panel.contentView?.layer?.mask = nil
        openingMask = nil
        openingFrom = nil
        inkFlow?.removeFromSuperlayer()
        query?.cancel()
        query = nil
        selected = ""
        selectionRect = nil
        selectionScreen = nil
        expanded = false
        panel.orderOut(nil)
    }

    @objc func expand() {
        if !expanded && panel.isVisible { openingFrom = panel.frame }
        expanded = true
        translator.translate(selected)
        openingFrom = nil
        guard panel.isVisible, let root = panel.contentView else { return }
        playInkFlow(in: root, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func updateFlow() {
        guard translator.job != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              expanded || (!showingSettings && window?.isVisible == true),
              let root = expanded ? panel.contentView : window?.contentView else {
            translationFlow?.removeFromSuperview()
            return
        }
        guard translationFlow?.superview !== root else { return }
        translationFlow?.removeFromSuperview()
        let flow = FlowView(rootView: TranslationFlow())
        flow.identifier = NSUserInterfaceItemIdentifier("InkTranslationFlow")
        flow.sizingOptions = []
        let inset: CGFloat = expanded ? 2 : 24
        let height: CGFloat = expanded ? 12 : 18
        let fromTop: CGFloat = expanded ? 32 : root.bounds.height - 22
        flow.frame = CGRect(x: inset, y: root.isFlipped ? fromTop : root.bounds.height - fromTop - height,
                            width: max(0, root.bounds.width - inset * 2), height: height)
        flow.autoresizingMask = [.width, expanded == root.isFlipped ? .maxYMargin : .minYMargin]
        root.addSubview(flow)
        translationFlow = flow
    }

    private func reveal(_ root: NSView, from origin: CGRect, in frame: CGRect) {
        guard let layer = root.layer else { return }
        // Screen and view coordinates both use a bottom-left origin. Clamp when
        // a selection near an edge forces the result onto the opposite side.
        let start = CGRect(
            x: min(max(0, origin.minX - frame.minX), frame.width - 44),
            y: min(max(0, origin.minY - frame.minY), frame.height - 32),
            width: 44, height: 32)
        let mask = CALayer()
        mask.frame = root.bounds
        mask.backgroundColor = NSColor.black.cgColor
        openingMask = mask
        let size = CABasicAnimation(keyPath: "bounds.size")
        size.fromValue = NSValue(size: start.size)
        size.toValue = NSValue(size: root.bounds.size)
        let center = CABasicAnimation(keyPath: "position")
        center.fromValue = NSValue(point: CGPoint(x: start.midX, y: start.midY))
        center.toValue = NSValue(point: mask.position)
        let group = CAAnimationGroup()
        group.animations = [size, center]
        group.duration = 0.32
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.22, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak mask, weak layer] in
            guard let self, let mask, self.openingMask === mask else { return }
            layer?.mask = nil
            self.openingMask = nil
            if self.expanded, self.panel.isVisible { self.render() }
        }
        layer.mask = mask
        mask.add(group, forKey: "unfold")
        CATransaction.commit()
    }

    // A single curved pulse travels under the header, behind the text.
    func playInkFlow(in root: NSView, reduceMotion: Bool) {
        inkFlow?.removeFromSuperlayer()
        guard !reduceMotion, let layer = root.layer else { return }
        let strip = CALayer()
        strip.name = "InkFlow"
        strip.frame = CGRect(x: 1, y: root.bounds.height - 43, width: root.bounds.width - 2, height: 42)
        strip.autoresizingMask = [.layerMinYMargin, .layerWidthSizable]
        strip.masksToBounds = true
        layer.insertSublayer(strip, at: 0)
        inkFlow = strip

        let wave = CAGradientLayer()
        wave.frame = CGRect(x: 0, y: 0, width: 248, height: 42)
        wave.startPoint = CGPoint(x: 0, y: 0.5)
        wave.endPoint = CGPoint(x: 1, y: 0.5)
        wave.colors = [red.withAlphaComponent(0).cgColor, red.withAlphaComponent(0.32).cgColor,
                       red.cgColor, NSColor(srgbRed: 1, green: 0.39, blue: 0.44, alpha: 1).cgColor]
        wave.locations = [0, 0.53, 0.91, 1]
        let shape = CAShapeLayer()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 10))
        path.addCurve(to: CGPoint(x: 175, y: 5), control1: CGPoint(x: 90, y: 10), control2: CGPoint(x: 133, y: 14))
        path.addCurve(to: CGPoint(x: 245, y: 9), control1: CGPoint(x: 218, y: -4), control2: CGPoint(x: 219, y: 9))
        path.addCurve(to: CGPoint(x: 206, y: 15), control1: CGPoint(x: 254, y: 11), control2: CGPoint(x: 241, y: 20))
        path.addCurve(to: CGPoint(x: 0, y: 38), control1: CGPoint(x: 138, y: 5), control2: CGPoint(x: 64, y: 38))
        path.closeSubpath()
        shape.path = path
        wave.mask = shape
        strip.addSublayer(wave)

        let flow = CABasicAnimation(keyPath: "position.x")
        flow.fromValue = 44 - wave.bounds.midX
        flow.toValue = strip.bounds.width + wave.bounds.midX
        flow.duration = 0.68
        flow.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.05, 0.25, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak strip] in strip?.removeFromSuperlayer() }
        wave.position.x = strip.bounds.width + wave.bounds.midX
        wave.add(flow, forKey: "flow")
        CATransaction.commit()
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
            if openingMask != nil && frame != panel.frame { return }
            if panel.frame != frame { panel.setFrame(frame, display: false) }
            resultTitle?.stringValue = translator.target
            resultTitle?.toolTip = translator.target
            copyButton?.isHidden = translator.result.isEmpty
            copyButton?.title = translator.status == "Copied" ? "copied" : "copy"
            if content.string != text {
                content.string = text
                content.sizeToFit()
                content.scrollToBeginningOfDocument(nil)
                if !translator.result.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    scroll.wantsLayer = true
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0.18
                    fade.toValue = 1
                    fade.duration = 0.19
                    fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    scroll.layer?.add(fade, forKey: "inkResult")
                }
            }
            return
        }
        resultScroll = nil
        resultTitle = nil
        copyButton = nil
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.layer = CALayer()
        root.wantsLayer = true
        root.layer?.backgroundColor = black.cgColor
        root.layer?.borderColor = red.cgColor
        root.layer?.borderWidth = 1
        func button(_ label: String, _ x: CGFloat, _ w: CGFloat, _ selector: Selector, filled: Bool = false) {
            let b = NSButton(title: label, target: self, action: selector)
            b.frame = CGRect(x: x, y: height-32, width: w, height: 32)
            b.autoresizingMask = [.minYMargin]
            if selector == #selector(copyResult) { copyButton = b }
            b.isBordered = false
            b.font = .monospacedSystemFont(ofSize: 13, weight: .bold)
            b.contentTintColor = filled ? .white : foreground
            b.layer = CALayer()
            b.wantsLayer = true
            b.layer?.backgroundColor = (filled ? red : black).cgColor
            root.addSubview(b)
        }
        button("INK", 0, 44, #selector(expand), filled: true)
        if expanded {
            let title = NSTextField(labelWithString: translator.target)
            title.frame = CGRect(x: 50, y: height-25, width: 194, height: 19)
            title.textColor = foreground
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
            content.textColor = foreground
            content.string = text
            content.isVerticallyResizable = true
            content.textContainer?.widthTracksTextView = true
            content.sizeToFit()
            scroll.documentView = content
            root.addSubview(scroll)
        }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fade = !panel.isVisible && animate
        panel.setFrame(frame, display: false)
        if fade { root.alphaValue = 0 }
        panel.contentView = root
        if let openingFrom, animate { reveal(root, from: openingFrom, in: frame) }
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
