import AppKit
import SwiftUI
import FoundationModels

@MainActor final class InkSettings: NSWindow {
    init() {
        let host = NSHostingView(rootView: PreferencesView())
        super.init(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "Ink Settings"
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        contentView = host
        center()
        setFrameAutosaveName("InkSettings")
    }
}

struct PreferencesView: View {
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
        "Turkish": "Günaydın", "Vietnamese": "Chào buổi sáng"
    ]
    private static let languages: [String] = {
        let english = Locale(identifier: "en")
        let names = SystemLanguageModel.default.supportedLanguages.compactMap { language in
            language.languageCode.flatMap { english.localizedString(forLanguageCode: $0.identifier) }
        }
        return Set(names + ["English", "Vietnamese"]).sorted()
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text("INK").font(.system(size: 32, weight: .black).width(.condensed)).foregroundStyle(accent)
                Text("/ settings").font(.system(size: 16, design: .monospaced))
                Spacer()
                Text("saved automatically").font(caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                row("Translate to", "Ink detects the source language.")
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
            HStack {
                row("Translate clipboard", "If the icon doesn’t appear, copy the text first.")
                Spacer()
                Text(Selection.shared.shortcutAvailable ? "⌃ ⌥ ⌘ T" : "INK → Translate Clipboard")
                    .font(caption).padding(.horizontal, 10).padding(.vertical, 6).background(Color(white: 0.14))
            }
            HStack {
                row("Accessibility", trusted ? "Allowed for text selection." : "Floating icon blocked. Enable Ink in Accessibility.")
                Spacer()
                Button(trusted ? "Manage…" : "Open System Settings…") {
                    if !trusted {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
            }
            HStack {
                Label(ready ? "Apple Intelligence · On this Mac" : "Apple Intelligence unavailable",
                      systemImage: ready ? "lock" : "exclamationmark.triangle")
                Spacer()
                Text("⌘,  Settings")
            }.font(caption).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 560)
        .background(Color(white: 9/255))
        .preferredColorScheme(.dark).tint(accent)
        .task {
            while !Task.isCancelled {
                trusted = AXIsProcessTrusted()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: target) { Selection.shared.preferencesChanged() }
        .onChange(of: paused) { Selection.shared.preferencesChanged() }
        .onChange(of: immediate) { Selection.shared.preferencesChanged() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            trusted = AXIsProcessTrusted()
            ready = SystemLanguageModel.default.availability == .available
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
                    }.font(caption).background(Color(white: 0.17))
                }.accessibilityHidden(true)
                HStack {
                    row(title, description)
                    Spacer(minLength: 4)
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? accent : Color.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(chosen ? accent.opacity(0.09) : Color(white: 0.08))
                .overlay(Rectangle().strokeBorder(chosen ? accent : Color(white: 0.24)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
