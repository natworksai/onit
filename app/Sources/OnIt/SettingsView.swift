import SwiftUI

/// The key for the chosen AI: reading, checking and saving it.
@MainActor
final class KeyEntry: ObservableObject {
    @Published var text = ""
    @Published private(set) var saved = false
    @Published private(set) var checking = false
    @Published private(set) var problem: String?

    func load(_ provider: Provider) {
        (text, problem) = ("", nil)
        saved = Keychain.key(for: provider)?.isEmpty == false
    }

    /// True once the key works and is saved.
    func save(for provider: Provider) async -> Bool {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !checking else { return false }
        (checking, problem) = (true, nil)
        defer { checking = false }
        switch await provider.check(key) {
        case .works where Keychain.save(key, for: provider):
            (text, saved) = ("", true)
            return true
        case .works: problem = "That key works, but your Mac couldn\u{2019}t save it. Unlock your Keychain and try again."
        case .rejected: problem = "That key doesn\u{2019}t work. Copy it again and paste it here."
        case .unreachable: problem = "I couldn\u{2019}t check the key. Are you online?"
        }
        return false
    }
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("provider") private var chosen = Provider.openai.rawValue
    @AppStorage("keepListening") private var keepListening = true
    @AppStorage("speakReplies") private var speakReplies = true
    @AppStorage("pauseOnMouse") private var pauseOnMouse = true
    @AppStorage("voice") private var voice = VoiceName.bella.rawValue
    @StateObject private var key = KeyEntry()
    @State private var speaker = Speaker()
    @State private var changing = false
    private var c: Palette { scheme == .dark ? .dark : .light }
    private var provider: Provider { Provider(rawValue: chosen) ?? .openai }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.heading2).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                row("AI", height: 60) { ProviderPicker(chosen: $chosen).frame(width: 132, alignment: .trailing) }
                row("Key", height: 60) {
                    if key.saved, !changing {
                        Label("Saved", systemImage: "checkmark").font(.label).foregroundStyle(c.success)
                    }
                    Button(changing ? "Cancel" : key.saved ? "Change" : "Add") { changing.toggle(); key.load(provider) }
                        .buttonStyle(PillButton(kind: .secondary, palette: c, small: true))
                }
                if changing {
                    KeyField(key: key, provider: provider, c: c) { changing = false }.padding(.vertical, 12)
                    Divider().overlay(c.border)
                }
                row("Shortcut", height: 60) { KeyCap("\u{2318} \u{21E7} Space", c) }
                toggle("Keep listening", $keepListening)
                toggle("Speak answers", $speakReplies)
                row("Voice", height: 60) {
                    Picker("Voice", selection: $voice) { ForEach(VoiceName.allCases) { Text($0.name).tag($0.rawValue) } }
                        .labelsHidden().pickerStyle(.menu).controlSize(.large).frame(width: 132, alignment: .trailing)
                }
                toggle("Pause when I move the mouse", $pauseOnMouse, last: true)
            }
            Text("OnIt asks before it sends, deletes or pays, but it can miss one, so keep an eye on it.").font(.body14).foregroundStyle(c.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 8, leading: 40, bottom: 32, trailing: 40))
        .frame(width: 480, height: changing ? 680 : 546, alignment: .topLeading)
        .background(c.surface).foregroundStyle(c.ink)
        .onAppear { key.load(provider) }
        .onChange(of: voice) { speaker.say("Hi, this is how I sound.", voice: .chosen, always: true) }
        .onChange(of: chosen) { key.load(provider); changing = false }
    }

    private func row<Control: View>(_ title: String, height: CGFloat, last: Bool = false, @ViewBuilder _ control: () -> Control) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.label)
                Spacer()
                control()
            }
            .frame(minHeight: height)
            if !last { Divider().overlay(c.border) }
        }
    }

    private func toggle(_ title: String, _ on: Binding<Bool>, last: Bool = false) -> some View {
        row(title, height: 52, last: last) { Toggle(title, isOn: on).labelsHidden().toggleStyle(.switch).tint(c.brand) }
    }
}

struct ProviderPicker: View {
    @Binding var chosen: String

    var body: some View {
        Picker("AI service", selection: $chosen) {
            ForEach(Provider.allCases) { Text($0.name).tag($0.rawValue) }
        }
        .labelsHidden().pickerStyle(.menu).controlSize(.large)
    }
}

/// Where a key is pasted. With `done` it has its own button; without, the screen around it saves.
struct KeyField: View {
    @ObservedObject var key: KeyEntry
    let provider: Provider
    let c: Palette
    var done: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Your \(provider.name) key").font(.label)
            HStack(spacing: 8) {
                SecureField(key.saved ? "Saved. Paste a new one to change it" : "Paste it here", text: $key.text)
                    .textFieldStyle(.plain).font(.body14)
                    .padding(.horizontal, 12).frame(height: 40).background(c.raised, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(key.problem == nil ? c.strong : c.danger))
                    .onSubmit(save)
                if done != nil {
                    Button(key.checking ? "Checking" : "Save", action: save)
                        .buttonStyle(PillButton(kind: .primary, palette: c)).disabled(key.checking)
                }
            }
            Text(key.problem ?? "Copy it from your account there. It\u{2019}s saved on this Mac and only used with them. They bill you for what you use.")
                .font(.small).foregroundStyle(key.problem == nil ? c.muted : c.danger).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        guard let done else { return }
        Task { if await key.save(for: provider) { done() } }
    }
}

struct KeyCap: View {
    let name: String
    let c: Palette
    init(_ name: String, _ c: Palette) { (self.name, self.c) = (name, c) }

    var body: some View {
        Text(name).font(.body14).foregroundStyle(c.muted).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(c.strong))
    }
}
