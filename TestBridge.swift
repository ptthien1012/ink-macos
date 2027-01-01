import AppKit
import SwiftUI

@main struct TestBridge {
    @MainActor static func main() async {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        if CommandLine.arguments.contains("--preview-setup") {
            NSApp.applicationIconImage = NSImage(contentsOfFile: "Ink.png")!
            let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 520, height: 490),
                                  styleMask: .titled, backing: .buffered, defer: false)
            let guide = NSHostingView(rootView: SetupGuide(trusted: false, installed: true) {})
            guide.isHidden = false
            guide.sizingOptions = []
            guide.frame = window.contentView!.bounds
            window.contentView = guide
            window.ignoresMouseEvents = true
            window.orderBack(nil)
            let start = Date()
            for frame in 0..<150 {
                let wait = Double(frame) / 15 - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                let image = guide.bitmapImageRepForCachingDisplay(in: guide.bounds)!
                guide.cacheDisplay(in: guide.bounds, to: image)
                try! image.representation(using: .png, properties: [:])!.write(to:
                    URL(fileURLWithPath: ".toolchain/preview-\(frame).png"))
            }
            return
        }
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
        let tall = CGRect(x: -1100, y: 190, width: 900, height: 400)
        let shrunk = Selection.frame(anchor: CGPoint(x: -800, y: 390), screen: screen,
                                     size: CGSize(width: 368, height: 300), bounds: tall)
        precondition(!shrunk.intersects(tall) && screen.contains(shrunk) && shrunk.height < 300)
        let selectionBox = CGRect(x: -780, y: 40, width: 310, height: 70)
        for size in [CGSize(width: 44, height: 32), CGSize(width: 368, height: 300)] {
            let frame = Selection.frame(anchor: CGPoint(x: -500, y: 40), screen: screen,
                                        size: size, bounds: selectionBox)
            precondition(screen.contains(frame) && frame.minY >= selectionBox.maxY)
        }
        print("Target choices:", InkLanguages.targets.count)
        if CommandLine.arguments.contains("--languages") {
            app.target = "Thai"
            app.translate("Hi")
            await app.job?.value
            print("Short greeting:", app.result)
            precondition(!app.result.isEmpty && app.result != "Hi")
            for name in InkLanguages.extra.keys.sorted() {
                app.target = name
                let start = Date()
                let before = app.revision
                app.translate("The train leaves at 9 tomorrow morning.")
                await app.job?.value
                print(name, Int(Date().timeIntervalSince(start)*1000), "ms", app.result, app.status)
                precondition(!app.result.isEmpty && app.result != app.source && app.revision == before+2)
                let result = app.result
                app.translate(app.source)
                precondition(app.job == nil && app.result == result)
            }
        }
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
        let ink = panel.contentView!.subviews.compactMap { $0 as? NSButton }.first { $0.title == "INK" }!
        precondition(ink.sendAction(ink.action!, to: ink.target))
        print("Popup expanded")
        precondition(panel.frame.width == 368)
        let shell = panel.contentView!
        func hasFlow(_ root: NSView) -> Bool {
            root.subviews.contains { $0.identifier?.rawValue == "InkTranslationFlow" }
        }
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        precondition(hasFlow(shell) == (motion && app.job != nil))
        func flowCount() -> Int { shell.layer?.sublayers?.filter { $0.name == "InkFlow" }.count ?? 0 }
        precondition(flowCount() == (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 1))
        popup.playInkFlow(in: shell, reduceMotion: true)
        precondition(flowCount() == 0)
        popup.playInkFlow(in: shell, reduceMotion: false)
        popup.playInkFlow(in: shell, reduceMotion: false)
        precondition(flowCount() == 1)
        try? await Task.sleep(for: .milliseconds(950))
        precondition(flowCount() == 0)
        precondition(shell.layer?.mask == nil)
        print("Popup animation complete")
        await app.job?.value
        precondition(panel.contentView === shell)
        precondition(!hasFlow(shell))
        popup.dismiss()
        precondition(!panel.isVisible)
        popup.present("Bonjour", at: location, immediately: true)
        precondition(hasFlow(panel.contentView!) == (motion && app.job != nil))
        precondition(panel.contentView!.layer!.sublayers?.contains { $0.name == "InkFlow" } != true)
        precondition(panel.isVisible && panel.frame.width == 368)
        await app.job?.value
        print("Immediate:", app.result)
        popup.dismiss()
        defaults.set("Vietnamese", forKey: "target")
        let main = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 540, height: 540),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        let content = main.contentView!
        precondition(Selection.needsGuide(enabled: true, trusted: false, skippedBuild: nil))
        precondition(Selection.needsGuide(enabled: true, trusted: false, skippedBuild: "old"))
        precondition(!Selection.needsGuide(enabled: true, trusted: false, skippedBuild: Selection.build))
        precondition(!Selection.needsGuide(enabled: false, trusted: false, skippedBuild: nil))
        precondition(!Selection.needsGuide(enabled: true, trusted: true, skippedBuild: nil))
        popup.start()
        popup.start()
        await Task.yield()
        popup.closeSettings()
        app.translate("The sunlight turns the river gold at sunset.")
        precondition(hasFlow(content) == (motion && app.job != nil))
        await app.job?.value
        precondition(!hasFlow(content) && !app.result.isEmpty)
        print("Translation flow: popup, immediate and main window cleaned up")
        let source = app.source
        popup.settings()
        popup.settings()
        try? await Task.sleep(for: .milliseconds(250))
        let view = main.contentView!
        precondition(view !== content && view.window === main && content.window == nil)
        _ = action(5, nil, 0)
        precondition(app.source == source && !source.isEmpty)
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".toolchain/settings.png"))
        print("Settings", view.bounds)
        main.setContentSize(NSSize(width: 490, height: 460))
        precondition(view.frame.width == 490)
        popup.closeSettings()
        precondition(main.contentView === content && source == app.source)
        popup.openPreferences(guide: true)
        precondition(popup.showingSettings && main.contentView !== content)
        popup.closeSettings()
        precondition(main.contentView === content)
        NSApp.applicationIconImage = NSImage(contentsOfFile: "Ink.png")!
        let url = URL(fileURLWithPath: "/Applications/Ink.app", isDirectory: true)
        let item = InkFileHandle.dragItem(url: url, icon: NSApp.applicationIconImage,
                                          center: NSPoint(x: 50, y: 60))
        precondition(item.draggingFrame == NSRect(x: 18, y: 28, width: 64, height: 64))
        let dragBoard = NSPasteboard.withUniqueName()
        defer { dragBoard.releaseGlobally() }
        precondition(dragBoard.writeObjects([item.item as! NSPasteboardWriting]))
        precondition(dragBoard.string(forType: .fileURL) == url.absoluteString)
        print("Setup drag:", url.path)
        var completions = 0
        for trusted in [false, true] {
            let guide = NSHostingView(rootView: SetupGuide(trusted: trusted) {
                completions += 1
                main.contentView = content
            })
            guide.sizingOptions = []
            guide.frame = content.bounds
            main.contentView = guide
            try? await Task.sleep(for: .milliseconds(875))
            let image = guide.bitmapImageRepForCachingDisplay(in: guide.bounds)!
            guide.cacheDisplay(in: guide.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: ".toolchain/guide-\(trusted).png"))
            if !trusted { precondition(completions == 0) }
        }
        try? await Task.sleep(for: .milliseconds(850))
        precondition(completions == 0 && main.contentView !== content)
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: main.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        precondition(main.performKeyEquivalent(with: enter))
        try? await Task.sleep(for: .milliseconds(1600))
        precondition(completions == 1 && main.contentView === content)
        print("Permission completion: returned to translator once")
        print("Setup: first launch, skipped, paused, granted, reopened")
        main.close()
    }
}
