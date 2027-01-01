import AppKit
import ServiceManagement
import SwiftUI
import FoundationModels
#if canImport(Sparkle)
import Sparkle

@MainActor final class InkUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = InkUpdates()
    @Published private(set) var version: String?
    @Published private(set) var checking = false
    @Published private(set) var message = ""
    @Published private(set) var releaseURL: URL?
    private struct Release: Decodable { let tag_name: String }
    @Published private(set) var automatic = false
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)

    func start() {
        guard Bundle.main.bundleIdentifier == "local.ink.translate" else { return }
        let updater = controller.updater
        automatic = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    func setAutomatic(_ enabled: Bool) {
        let updater = controller.updater
        if enabled { updater.automaticallyChecksForUpdates = true }
        updater.automaticallyDownloadsUpdates = enabled
        if !enabled { updater.automaticallyChecksForUpdates = false }
        start()
    }

    func check() {
        guard !checking, controller.updater.canCheckForUpdates else { return }
        releaseURL = nil
        checking = true
        message = "Checking…"
        if version != nil {
            controller.checkForUpdates(nil)
        } else {
            controller.updater.checkForUpdateInformation()
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        version = item.displayVersionString
        message = "Version \(item.displayVersionString) available"
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        version = nil
        message = "Up to date"
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        start()
        guard error != nil, message == "Checking…" else {
            checking = false
            return
        }
        version = nil
        // GitHub is informational only. Installation always goes through Sparkle.
        Task {
            defer { checking = false }
            let url = URL(string: "https://api.github.com/repositories/1518483001/releases/latest")!
            do {
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10))
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                else { throw URLError(.badServerResponse) }
                let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
                guard tag.wholeMatch(of: #/^v?[0-9]+\.[0-9]+\.[0-9]+$/#) != nil else {
                    throw URLError(.cannotParseResponse)
                }
                let latest = String(tag.drop(while: { $0 == "v" }))
                switch current.compare(latest, options: .numeric) {
                case .orderedDescending: message = "Ahead of GitHub \(latest)"
                case .orderedSame: message = "Latest on GitHub"
                case .orderedAscending:
                    message = "\(latest) available"
                    releaseURL = URL(string: "https://github.com/ptthien1012/ink-macos/releases/latest")
                }
            } catch {
                message = "Updates unavailable"
                releaseURL = URL(string: "https://github.com/ptthien1012/ink-macos/releases/latest")
            }
        }
    }
}

private struct UpdateRow: View {
    @ObservedObject var updates = InkUpdates.shared
    var body: some View {
        Toggle("Automatic Updates", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
            .toggleStyle(.switch).frame(maxWidth: .infinity, alignment: .leading)
        HStack {
            Text("Ink \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.system(size: 14, weight: .semibold))
            Text(updates.message).foregroundStyle(.secondary).font(.system(size: 12))
            Spacer()
            if let url = updates.releaseURL { Link("GitHub", destination: url) }
            Button(updates.version == nil ? "Check for Updates" : "Update Ink") { updates.check() }
                .disabled(updates.checking)
        }.onAppear { updates.start() }
    }
}
#endif

private struct InkCurrent: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let x = rect.width * (progress * 2 - 0.5)
        let y = rect.midY
        var p = Path()
        p.move(to: CGPoint(x: -rect.width, y: y))
        p.addLine(to: CGPoint(x: x - 210, y: y))
        p.addCurve(to: CGPoint(x: x + 160, y: y),
                   control1: CGPoint(x: x - 36, y: y + 2),
                   control2: CGPoint(x: x - 12, y: -24))
        p.addLine(to: CGPoint(x: 2 * rect.width, y: y))
        p.addLine(to: CGPoint(x: 2 * rect.width, y: y + 2))
        p.addLine(to: CGPoint(x: x + 160, y: y + 2))
        p.addCurve(to: CGPoint(x: x - 210, y: y + 2),
                   control1: CGPoint(x: x + 40, y: y + 2),
                   control2: CGPoint(x: x - 100, y: y + 24))
        p.addLine(to: CGPoint(x: -rect.width, y: y + 2))
        p.closeSubpath()
        return p
    }
}

// All positions are whole pixels on a three-point grid. The repeating sequence
// has a bounded height and drains from left to right before starting again.
private struct PixelRain: View {
    let still: Bool
    @State private var start = Date()
    private let colors = [0x70051d, 0xb40829, 0xe51334, 0xff3543, 0xff9380].map {
        Color(red: Double($0 >> 16) / 255, green: Double(($0 >> 8) & 255) / 255,
              blue: Double($0 & 255) / 255)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 18, paused: still)) { tick in
            let t = still ? 5.4 : max(0, tick.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 10)
            Canvas { context, size in
                let width = Int(size.width / 3), floor = Int(size.height / 3) - 1
                func block(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ shade: Int) {
                    let rect = CGRect(x: x * 3, y: y * 3, width: w * 3, height: h * 3)
                    context.fill(Path(rect), with: .color(colors[shade]))
                }
                block(0, floor, width + 1, 1, 0)
                for i in 0...(width / 9) {
                    let x = i * 9 + 4
                    let delay = Double((i * 13 + 5) % 23) * 0.075
                    let drain = max(0, t - 8.1 - Double(x) / Double(width) * 1.1)
                    let base = floor + Int(drain * 24)
                    for layer in 0..<(2 + (i * 7 + 1) % 3) {
                        let age = t - delay - Double(layer) * 1.75
                        guard age >= 0 else { break }
                        let surface = base - layer * 3
                        if age < 0.84 {
                            let y = Int(pow(age / 0.84, 2) * Double(surface + 1)) - 1
                            block(x, y - 6, 1, 3, 2)
                            block(x - 1, y - 4, 3, 4, 2)
                            block(x - 2, y - 3, 5, 3, 2)
                            block(x - 1, y, 3, 1, 1)
                            block(x - 1, y - 3, 1, 2, 4)
                            block(x + 1, y - 1, 2, 1, 1)
                        } else {
                            block(x - 4, surface - 2, 9, 2, 1)
                            block(x - 3, surface - 3, 7, 2, 2)
                            block(x - 2, surface - 3, 4, 1, 3)
                            if age < 1.16 {
                                let frame = Int((age - 0.84) * 15)
                                for sign in [-1, 1] {
                                    block(x + sign * (3 + frame), surface - [4, 6, 7, 6, 4][frame], 1, 1, 3)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// Supply the application as a Finder file URL even when System Settings is frontmost.
final class InkFileHandle: NSView, NSDraggingSource {
    var icon = NSImage()
    private var start: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) {
        start = nil
        NSCursor.openHand.set()
    }
    static func dragItem(url: URL, icon: NSImage, center: NSPoint) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(NSRect(x: center.x - 32, y: center.y - 32, width: 64, height: 64),
                              contents: icon)
        return item
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, hypot(event.locationInWindow.x - start.x,
                               event.locationInWindow.y - start.y) >= 3 else { return }
        self.start = nil
        let item = Self.dragItem(url: Bundle.main.bundleURL, icon: icon,
                                 center: convert(event.locationInWindow, from: nil))
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}

private struct FileDragArea: NSViewRepresentable {
    let icon: NSImage
    func makeNSView(context: Context) -> InkFileHandle { InkFileHandle() }
    func updateNSView(_ view: InkFileHandle, context: Context) { view.icon = icon }
}

private struct InkCurtain: View, Animatable {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let columns = Int(ceil(size.width / 12))
            let rows = Int(ceil(size.height / 6)) + 6
            for i in 0..<columns {
                let delay = Double((i * 17 + i * i * 3) % 29) / 150
                let fall = min(1, max(0, (progress - delay) / 0.36))
                let clear = min(1, max(0, (progress - 0.59 - delay) / 0.21))
                let top = Int(clear * clear * Double(rows)) * 6
                let bottom = Int(fall * fall * Double(rows)) * 6
                guard bottom > top else { continue }
                let x = i * 12
                let shade = 0.65 + Double(i % 5) * 0.035
                context.fill(Path(CGRect(x: x, y: top, width: 12, height: bottom - top)),
                             with: .color(Color(red: shade, green: 0.025, blue: 0.13)))
                context.fill(Path(CGRect(x: x, y: bottom - 6, width: 12, height: 6)),
                             with: .color(Color(red: 1, green: 0.15, blue: 0.21)))
                if i % 3 == 0 {
                    context.fill(Path(CGRect(x: x + 3, y: bottom + 12, width: 6, height: 12)),
                                 with: .color(.red))
                }
            }
        }
    }
}

struct SetupGuide: View {
    private static let icon = Bundle.main.url(forResource: "InkBubble", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage!
    let trusted: Bool
    var installed = Bundle.main.bundlePath == "/Applications/Ink.app"
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var requested = false
    @State private var opening = false
    @State private var curtain = 0.0
    @State private var continuing = false
    @State private var demonstrateDrag = false
    private let crimson = Color(red: 0.81, green: 0.055, blue: 0.16)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Image(nsImage: Self.icon).resizable().frame(width: 54, height: 54)
                        .accessibilityLabel("Ink application")
                    if !trusted {
                        Text("Drag Ink").font(.headline)
                        Image(systemName: "hand.point.up.left.fill")
                            .offset(x: demonstrateDrag ? 14 : 0)
                            .padding(.trailing, 20).accessibilityHidden(true)
                            .task(id: requested) {
                                demonstrateDrag = false
                                guard !reduceMotion else { return }
                                try? await Task.sleep(for: .milliseconds(350))
                                guard !Task.isCancelled else { return }
                                withAnimation(.easeInOut(duration: 0.7).repeatCount(4, autoreverses: true)) {
                                    demonstrateDrag = true
                                }
                            }
                    }
                }.padding(.leading, 4)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(trusted ? 0 : 0.06)))
                .overlay {
                    if !trusted {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        FileDragArea(icon: Self.icon)
                            .help("Drag Ink.app into the Accessibility list in System Settings")
                    }
                }
                Spacer()
                Text(trusted ? "02 / 02   READY" : "01 / 02   ACCESSIBILITY")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }.padding(.horizontal, 28).padding(.top, 24)
            ZStack {
                if trusted {
                    InkCurrent(progress: reduceMotion ? 0.5 : progress)
                        .fill(LinearGradient(colors: [crimson, Color(red: 1, green: 0.19, blue: 0.07), crimson], startPoint: .leading, endPoint: .trailing))
                    InkCurrent(progress: reduceMotion ? 0.42 : progress * 0.92)
                        .fill(crimson.opacity(0.84)).scaleEffect(x: 1, y: -0.65)
                } else {
                    PixelRain(still: reduceMotion)
                }
            }.frame(height: 66).clipped().padding(.bottom, 14).accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(trusted ? "You’re ready to translate." : "Translate where you read.")
                        .font(.system(size: 27, weight: .semibold))
                    if trusted {
                        Label("Accessibility allowed", systemImage: "checkmark.circle.fill")
                        if UserDefaults.standard.bool(forKey: "paused") {
                            Text("Turn on Selection translation in Ink Settings, then select a sentence in Notes.")
                        } else {
                            Text("Select a sentence in another app, like Notes. " +
                                 (UserDefaults.standard.bool(forKey: "immediate") ? "Ink will show the translation below it." : "Click the floating INK button to translate."))
                        }
                    } else {
                        Text("Ink uses Accessibility to read the text you select in other apps and show the translation beside it.")
                        Label("Open Privacy & Security → Accessibility.", systemImage: "1.circle")
                        Label("Drag Ink from above into the Accessibility list, then turn it on. Or click + and choose Ink in Applications.", systemImage: "2.circle")
                        if !installed {
                            Text("Move Ink to Applications and reopen it there before granting access.")
                        } else if requested {
                            Text("Still blocked? Remove the old Ink entry with −, then add Ink again. This screen updates automatically.")
                        } else {
                            Text("Prefer to skip? You can still paste text into Ink.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }.font(.system(size: 15)).lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 32)
            }
            HStack {
                if !trusted {
                    Button("Not now") {
                        UserDefaults.standard.set(Selection.build, forKey: "skipSetupBuild")
                        finish()
                    }.buttonStyle(.plain)
                }
                Spacer()
                if trusted {
                    Button("Start translating") { continuing = true }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(crimson)
                        .keyboardShortcut(.defaultAction)
                        .disabled(continuing)
                } else {
                    Button("Open Accessibility…") {
                        guard !opening else { return }
                        opening = true
                        requested = NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }.buttonStyle(.borderedProminent).controlSize(.large).tint(crimson)
                        .disabled(opening)
                        .task(id: opening) {
                            guard opening else { return }
                            try? await Task.sleep(for: .seconds(1))
                            opening = false
                        }
                }
            }.padding(.horizontal, 32).padding(.vertical, 20)
        }.background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if !reduceMotion {
                InkCurtain(progress: curtain).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .task(id: trusted) {
            curtain = 0
            progress = 0.5
            continuing = false
            if trusted { Selection.shared.revealSetup() }
        }
        .task(id: continuing && trusted) {
            guard continuing && trusted else { return }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.8)) { progress = 1 }
                withAnimation(.linear(duration: 1.15)) { curtain = 1 }
                try? await Task.sleep(for: .milliseconds(1200))
            }
            guard !Task.isCancelled else { return }
            finish()
        }
    }
}

struct PreferencesView: View {
    @State private var login = SMAppService.mainApp.status
    @State private var loginError = false
    @AppStorage("lightMode") private var light = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wave = 0
    @State var showGuide = false
    let back: () -> Void
    @AppStorage("target") private var target = "Vietnamese"
    @AppStorage("paused") private var paused = false
    @AppStorage("immediate") private var immediate = false
    @State private var trusted = AXIsProcessTrusted()
    @State private var ready = SystemLanguageModel.default.availability == .available
    private let accent = Color(red: 220/255, green: 31/255, blue: 58/255)
    private let caption = Font.system(size: 12, design: .monospaced)
    private static let greetings = [
        "Danish": "Godmorgen", "German": "Guten Morgen", "English": "Good morning",
        "Spanish": "Buenos días", "French": "Bonjour", "Italian": "Buongiorno",
        "Japanese": "おはようございます", "Korean": "좋은 아침입니다", "Norwegian Bokmål": "God morgen",
        "Dutch": "Goedemorgen", "Portuguese": "Bom dia", "Swedish": "God morgon",
        "Turkish": "Günaydın", "Vietnamese": "Chào buổi sáng",
        "Arabic": "صباح الخير", "Finnish": "Hyvää huomenta", "Hebrew": "בוקר טוב",
        "Hindi": "सुप्रभात", "Indonesian": "Selamat pagi", "Malay": "Selamat pagi",
        "Polish": "Dzień dobry", "Russian": "Доброе утро", "Thai": "สวัสดีตอนเช้า",
        "Ukrainian": "Доброго ранку"
    ]
    private static let languages = InkLanguages.targets

    var body: some View {
        Group {
            if showGuide {
                SetupGuide(trusted: trusted) {
                    if trusted && !AXIsProcessTrusted() {
                        trusted = false
                    } else {
                        back()
                    }
                }
            } else {
                preferences
            }
        }.environment(\.colorScheme, light ? .light : .dark)
        .preferredColorScheme(light ? .light : .dark)
        .task {
            while !Task.isCancelled {
                trusted = AXIsProcessTrusted()
                ready = SystemLanguageModel.default.availability == .available
                login = SMAppService.mainApp.status
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var preferences: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: back) {
                    Label("Translate", systemImage: "chevron.left")
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("/ settings").font(.system(size: 14, design: .monospaced)).foregroundStyle(accent)
                Spacer()
                Button(light ? "Use dark mode" : "Use light mode") {
                    guard wave == 0 else { return }
                    if reduceMotion { light.toggle(); return }
                    Task { @MainActor in
                        for frame in 1...26 {
                            wave = frame
                            if frame == 13 { light.toggle() }
                            try? await Task.sleep(for: .milliseconds(20))
                        }
                        wave = 0
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 8)
            Divider()
            ScrollView {
                controls.padding(.horizontal, 24).padding(.vertical, 16)
            }
        }
        .background(Color(white: light ? 0.98 : 9/255))
        .overlay {
            if wave > 0 {
                Canvas { ctx, size in
                    let radius = hypot(size.width, size.height) + 32
                    let front = radius * CGFloat(wave)/12
                    let tail = radius * CGFloat(wave-13)/13
                    for y in stride(from: 0, to: Int(size.height), by: 16) {
                        for x in stride(from: 0, to: Int(size.width), by: 16) {
                            let distance = hypot(CGFloat(x)-size.width+84, CGFloat(y)-42) + CGFloat((x*7+y*13)%23)
                            guard distance < front && distance >= tail else { continue }
                            let color: Color = tail >= 0 && distance-tail < 36 ? .white : accent
                            ctx.fill(Path(CGRect(x:x,y:y,width:16,height:16)), with:.color(color))
                        }
                    }
                }.allowsHitTesting(false)
            }
        }
        .tint(accent)
        .onChange(of: light) { Translator.shared.revision += 1; Selection.shared.preferencesChanged() }
        .onChange(of: target) { Selection.shared.preferencesChanged() }
        .onChange(of: paused) { Selection.shared.preferencesChanged() }
        .onChange(of: immediate) { Selection.shared.preferencesChanged() }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("Open at Login", isOn: Binding(get: { login == .enabled }, set: { enabled in
                let service = SMAppService.mainApp
                loginError = false
                do {
                    if enabled && service.status == .requiresApproval {
                        SMAppService.openSystemSettingsLoginItems()
                    } else if enabled { try service.register() }
                    else { try service.unregister() }
                } catch { loginError = true }
                login = service.status
            })).toggleStyle(.switch).frame(maxWidth: .infinity, alignment: .leading)
            if login == .requiresApproval || loginError {
                Button(login == .requiresApproval ? "Allow Ink in Login Items…" : "Couldn’t save. Check Login Items…") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
            Divider()
            HStack {
                row("Translate to", InkLanguages.extra[target] == nil ? "Ink detects the source language." : "Requires downloaded translation languages.")
                Spacer()
                Picker("Translate to", selection: $target) {
                    ForEach(Self.languages.contains(target) ? Self.languages : [target] + Self.languages, id: \.self) {
                        Text($0).tag($0)
                    }
                }.labelsHidden().frame(width: 184)
            }
            Divider()
            HStack {
                row("Selection translation", paused ? "Paused. Paste and Services still work." : "Select text in another app to use Ink.")
                Spacer()
                Toggle("Selection translation", isOn: Binding(get: { !paused }, set: { paused = !$0 }))
                    .labelsHidden().toggleStyle(.switch)
            }
            HStack(spacing: 12) {
                option(false, "Show icon first", "Click INK to translate.")
                option(true, "Translate immediately", "Show the result below the text.")
            }
            .disabled(paused).opacity(paused ? 0.55 : 1)
            Divider()
            #if canImport(Sparkle)
            UpdateRow()
            #endif
            HStack {
                row("Translate clipboard", "If the icon doesn’t appear, copy the text first.")
                Spacer()
                Text(Selection.shared.shortcutAvailable ? "⌃ ⌥ ⌘ T" : "INK → Translate Clipboard")
                    .font(caption).padding(.horizontal, 10).padding(.vertical, 6).background(Color.primary.opacity(0.08))
            }
            HStack {
                row("Accessibility", trusted ? "Allowed for text selection." : "Floating icon blocked. Enable Ink in Accessibility.")
                Spacer()
                if !trusted { Button("Setup guide") { showGuide = true } }
                if trusted {
                    Button("Manage…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
            HStack {
                Label(InkLanguages.extra[target] != nil ? "Apple Translation · On this Mac" :
                        (ready ? "Apple Intelligence · On this Mac" : "Apple Intelligence unavailable"),
                      systemImage: ready || InkLanguages.extra[target] != nil ? "lock" : "exclamationmark.triangle")
                Spacer()
            }.font(caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func option(_ instant: Bool, _ title: String, _ description: String) -> some View {
        let chosen = instant == immediate
        return Button { immediate = instant } label: {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(target == "English" ? "Bonjour" : "Good morning").font(caption).padding(.horizontal, 4)
                        .background(Color.white.opacity(0.2))
                    HStack(spacing: 0) {
                        Text("INK").bold().padding(.horizontal, 6).padding(.vertical, 3)
                            .foregroundStyle(.white).background(accent)
                        if instant {
                            Text(Self.greetings[target] ?? "Translation")
                                .lineLimit(1).padding(.horizontal, 6)
                        }
                    }.font(caption).background(Color.primary.opacity(0.10))
                }.accessibilityHidden(true)
                HStack {
                    row(title, description)
                    Spacer(minLength: 4)
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? accent : Color.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(chosen ? accent.opacity(0.09) : Color.primary.opacity(0.05))
                .overlay(Rectangle().strokeBorder(chosen ? accent : Color.primary.opacity(0.22)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
