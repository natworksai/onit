import AppKit
import SwiftUI

/// What macOS lets OnIt do. The driver inside OnIt.app works with these too.
@MainActor
final class Permissions: ObservableObject {
    enum Kind: String { case accessibility = "Accessibility", screen = "ScreenCapture", microphone = "Microphone" }

    @Published private(set) var allowed: Set<Kind> = []

    /// Reads without ever raising a question.
    func refresh() {
        var now: Set<Kind> = Microphone.allowed ? [.microphone] : []
        if AXIsProcessTrusted() { now.insert(.accessibility) }
        if CGPreflightScreenCaptureAccess() { now.insert(.screen) }
        if now != allowed { allowed = now }
    }

    func allow(_ kind: Kind) {
        switch kind {
        case .microphone:
            Task {
                if await !Microphone.ask() { Permissions.open(.microphone) }
                refresh()
            }
        // Asking puts OnIt in the list in System Settings, where the person switches it on.
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        case .screen:
            if !CGRequestScreenCaptureAccess() { Permissions.open(.screen) }
        }
    }

    static func open(_ kind: Kind) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(kind.rawValue)")!)
    }
}

struct SetupView: View {
    let finish: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("provider") private var chosen = Provider.openai.rawValue
    @StateObject private var permissions = Permissions()
    @StateObject private var key = KeyEntry()
    @State var step = 1
    private var c: Palette { scheme == .dark ? .dark : .light }
    private var provider: Provider { Provider(rawValue: chosen) ?? .openai }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(["Let OnIt help on your Mac", "Connect your AI", "You\u{2019}re ready"][step - 1])
                .font(.heading2).accessibilityAddTraits(.isHeader)
            switch step {
            case 1: access
            case 2: connect
            default: guide
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { Capsule().fill($0 == step ? c.brand : c.strong).frame(width: $0 == step ? 18 : 6, height: 6) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Step \(step) of 3")
                Spacer()
                if step > 1 { Button("Back") { step -= 1 }.buttonStyle(PillButton(kind: .ghost, palette: c)) }
                Button(key.checking ? "Checking" : step == 3 ? "Start" : "Next", action: next)
                    .buttonStyle(PillButton(kind: .primary, palette: c)).keyboardShortcut(.defaultAction).disabled(key.checking)
            }
        }
        .padding(EdgeInsets(top: 12, leading: 40, bottom: 28, trailing: 40))
        .frame(width: 480, height: 440)
        .background(c.surface).foregroundStyle(c.ink)
        .onAppear { key.load(provider) }
        .onChange(of: chosen) { key.load(provider) }
        .task(id: step) {
            // Answers are given in System Settings, so they are read again while this step shows.
            while step == 1, !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func next() {
        if step == 3 { return finish() }
        // A pasted key is checked before going on. Without one, it can be added later in Settings.
        guard step == 2, !key.text.isEmpty else { return step += 1 }
        Task { if await key.save(for: provider) { step = 3 } }
    }

    private var access: some View {
        VStack(spacing: 0) {
            permission("cursorarrow", "Click and type for you", "Your Mac calls this Accessibility", .accessibility)
            Divider().overlay(c.border)
            permission("display", "See your screen", "Your Mac calls this Screen Recording", .screen)
            Divider().overlay(c.border)
            permission("mic", "Hear you", "Only needed if you want to talk", .microphone)
        }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Which one do you use?").font(.label)
                ProviderPicker(chosen: $chosen)
            }
            KeyField(key: key, provider: provider, c: c)
        }
    }

    private var guide: some View {
        VStack(spacing: 0) {
            lesson("Hold it and talk") { KeyCap("\u{2318} \u{21E7} Space", c) }
            Divider().overlay(c.border)
            lesson("Stops OnIt right away") { KeyCap("Esc", c) }
            Divider().overlay(c.border)
            lesson("It checks with you before it sends, deletes or pays") {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .medium)).foregroundStyle(c.brand).accessibilityHidden(true)
            }
        }
    }

    private func permission(_ symbol: String, _ title: String, _ note: String, _ kind: Permissions.Kind) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(c.brand).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.label)
                Text(note).font(.small).foregroundStyle(c.muted)
            }
            Spacer()
            if permissions.allowed.contains(kind) {
                Label("On", systemImage: "checkmark").font(.label).foregroundStyle(c.success)
            } else {
                Button("Allow") { permissions.allow(kind) }.buttonStyle(PillButton(kind: .secondary, palette: c, small: true))
                    .accessibilityLabel("Allow: \(title)")
            }
        }
        .frame(minHeight: 68)
    }

    private func lesson<Sign: View>(_ title: String, @ViewBuilder _ sign: () -> Sign) -> some View {
        HStack(spacing: 16) {
            sign().frame(width: 104, alignment: .leading)
            Text(title).font(.label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 68)
    }
}
