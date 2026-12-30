import AppKit

@main struct TestBridge {
    @MainActor static func main() async {
        _ = NSApplication.shared
        if CommandLine.arguments.contains("--fixture") {
            NSApp.setActivationPolicy(.regular)
            let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 320, height: 100),
                                  styleMask: .titled, backing: .buffered, defer: false)
            let field = NSTextView(frame: window.contentView!.bounds)
            field.string = "Selection test 123"
            window.contentView = field
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(field)
            NSApp.activate(ignoringOtherApps: true)
            field.selectAll(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(field)
                field.selectAll(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.stop(nil) }
            NSApp.run()
            return
        }
        if AXIsProcessTrusted() {
            let child = Process()
            child.executableURL = Bundle.main.executableURL
            child.arguments = ["--fixture"]
            try! child.run()
            defer { if child.isRunning { child.terminate() } }
            try? await Task.sleep(for: .seconds(1))
            let found = selection(pid: child.processIdentifier, pointer: nil)
            print("Cross-process text:", found?.0 == "Selection test 123", "bounds:", found?.1 != nil)
            precondition(found?.0 == "Selection test 123")
        }
        let screen = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        for point in [CGPoint(x: -1199, y: 5), CGPoint(x: -10, y: 799)] {
            let rect = Selection.frame(anchor: point, screen: screen, size: CGSize(width: 368, height: 200))
            precondition(screen.contains(rect))
        }
        let app = Translator.shared
        app.target = "Vietnamese"
        app.translate("   ")
        precondition(app.job == nil && !app.status.isEmpty)
        app.translate(String(repeating: "x", count: 6001))
        precondition(app.source.isEmpty && app.job == nil)
        app.translate("A cancelled request")
        let old = app.job
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "target")
        defer { defaults.set(previous, forKey: "target") }
        defaults.set("English", forKey: "target")
        Selection.shared.preferencesChanged()
        await old?.value
        precondition(app.result.isEmpty && app.target == "English")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var error: NSString?
        for (language, text) in [("Vietnamese", "The train leaves at 9 tomorrow morning."),
                                 ("English", "Tôi sẽ đến vào sáng mai.")] {
            app.target = language
            board.clearContents()
            board.setString(text, forType: .string)
            app.translateSelection(board, userData: nil, error: &error)
            await app.job?.value
            print(language, app.result, app.status)
            precondition(app.source == text && !app.result.isEmpty && app.result != text)
            var bytes = [UInt8](repeating: 0, count: 32768)
            let count = readText(1, &bytes, bytes.count)
            precondition(String(decoding: bytes.prefix(count), as: UTF8.self) == app.result)
        }
        let popup = Selection.shared
        popup.registerShortcut()
        print("Shortcut:", popup.shortcutAvailable)
        let location = CGPoint(x: 500, y: 500)
        popup.present("Good morning", at: location, immediately: false)
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        precondition(panel.frame.width == 44 && app.job == nil)
        popup.expand()
        precondition(panel.frame.width == 368)
        await app.job?.value
        popup.dismiss()
        precondition(!panel.isVisible)
        popup.present("Bonjour", at: location, immediately: true)
        precondition(panel.isVisible && panel.frame.width == 368)
        await app.job?.value
        print("Immediate:", app.result)
        popup.dismiss()
        defaults.set("Vietnamese", forKey: "target")
        let settings = InkSettings()
        settings.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(250))
        let view = settings.contentView!
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".toolchain/settings.png"))
        print("Settings", view.bounds)
        settings.close()
    }
}
