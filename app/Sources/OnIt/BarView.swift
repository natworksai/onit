import SwiftUI

/// The bar that floats over every app. It says what is going on in a few plain words, never how.
struct BarView: View {
    @ObservedObject var session: Session
    @FocusState private var writing: Bool
    private let c = Palette.dark

    var body: some View {
        content
            .frame(width: session.phase == .idle ? nil : 440)
            .background(c.raised, in: shape)
            .overlay(shape.strokeBorder(c.strong))
            .foregroundStyle(c.ink)
            .environment(\.colorScheme, .dark)
            .fixedSize()
            // The menu bar icon can be hidden when that bar is full, so the same menu is here too.
            .contextMenu {
                if session.voiceOn { Button("Turn voice off", action: session.voiceOff) }
                Button("Settings", action: session.openSettings)
                Button("Set up OnIt", action: session.openSetup)
                Button("Quit OnIt") { NSApp.terminate(nil) }
            }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: session.phase == .idle ? 27 : 16, style: session.phase == .idle ? .circular : .continuous) }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .idle: idle
        case .typing: typing
        case .asking: asking
        case .listening: listening
        case .fetching: row { spinner } buttons: { button("Cancel", .secondary, session.close) }
        case .ready: row { tick } buttons: { button("Talk", .primary) { session.talk() } }
        case .working:
            row(title: session.hearing.isEmpty ? "On it" : session.hearing) { spinner } buttons: { button("Stop", .secondary, session.stop) }
        case .paused:
            row(title: "Paused") { badge("pause.fill", c.info, c.infoSubtle) } buttons: {
                button("Stop", .ghost, session.stop)
                button("Continue", .primary, session.resume)
            }
        case .stopped:
            row { badge("stop.fill", c.ink, c.sunken) } buttons: { button("Continue", .secondary, session.resume) }
        case .done: row { tick } buttons: { EmptyView() }
        case .answer: row { EmptyView() } buttons: { button("Close", .ghost, session.close) }
        case .failed:
            row { badge("exclamationmark", c.danger, c.dangerSubtle) } buttons: {
                button("Close", .ghost, session.close)
                switch session.fix {
                case .key: button("Fix", .primary) { session.close(); session.openSettings() }
                case .microphone: button("Fix", .primary) { session.close(); Permissions.open(.microphone) }
                case nil: button("Try again", .primary, session.tryAgain)
                }
            }
        }
    }

    private var spinner: some View { ProgressView().controlSize(.small).tint(c.brand).frame(width: 36, height: 36) }
    private var tick: some View { badge("checkmark", c.success, c.successSubtle) }

    private var idle: some View {
        HStack(spacing: 8) {
            start
            Button { session.talk() } label: {
                Image(systemName: "mic").font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40).foregroundStyle(c.onBrand).background(c.brand, in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Talk")
        }
        .padding(.vertical, 6).padding(.leading, 16).padding(.trailing, 6)
    }

    private var start: some View {
        Button(action: session.type) {
            HStack(spacing: 12) {
                if let logo = Art.image("onit-logo-dark") {
                    Image(nsImage: logo).resizable().scaledToFit().frame(height: 26).accessibilityLabel("OnIt")
                } else {
                    Text("OnIt").font(.heading3)
                }
                Text("\u{2318} \u{21E7} Space").font(.body14).foregroundStyle(c.muted).lineLimit(1).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(c.strong))
            }
            .frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Type what you want done")
    }

    private var typing: some View {
        HStack(spacing: 8) {
            TextField("What should I do?", text: $session.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.body16).lineLimit(1...5).focused($writing)
                .onSubmit(session.submit)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(writing ? c.brand : c.strong))
            Button { session.talk() } label: {
                Image(systemName: "mic").font(.system(size: 17, weight: .medium))
                    .frame(width: 40, height: 40).contentShape(Circle())
                    .overlay(Circle().strokeBorder(c.strong))
            }
            .buttonStyle(.plain).accessibilityLabel("Talk instead")
            Button(action: session.submit) {
                Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold))
                    .frame(width: 40, height: 40).foregroundStyle(c.onBrand).background(c.brand, in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Start")
        }
        .padding(12)
        .onAppear { writing = true }
        .onExitCommand(perform: session.close)
    }

    private var listening: some View {
        HStack(spacing: 12) {
            LevelBars(level: session.level, color: c.brand).frame(width: 36, height: 36)
            Text(session.text.isEmpty ? "Listening" : session.text).font(.body16).lineLimit(3).truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: session.stop) {
                Image(systemName: "stop.fill").font(.system(size: 14))
                    .frame(width: 40, height: 40).contentShape(Circle()).overlay(Circle().strokeBorder(c.strong))
            }
            .buttonStyle(.plain).accessibilityLabel("Turn voice off").help("Turn voice off")
        }
        .padding(12)
    }

    private var asking: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                badge("hand.raised.fill", c.warning, c.warningSubtle)
                Text(session.question?.text ?? "").font(.heading3).fixedSize(horizontal: false, vertical: true)
            }
            let details = session.question?.details ?? []
            // What is about to go out is shown whole. Only something very long scrolls.
            if details.reduce(0, { $0 + $1.value.count }) > 1200 {
                ScrollView { written(details) }.frame(height: 320).background(c.sunken, in: RoundedRectangle(cornerRadius: 10))
            } else if !details.isEmpty {
                written(details).background(c.sunken, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 8) {
                Spacer()
                button(no, .secondary) { session.answer(false) }
                button(session.question?.yes ?? "Go ahead", .primary) { session.answer(true) }
            }
        }
        .padding(16)
    }

    private func written(_ details: [(label: String, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(details.indices, id: \.self) { index in
                (Text(details[index].label.isEmpty ? "" : details[index].label + "  ").foregroundStyle(c.muted)
                    + Text(details[index].value)).font(.body14).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10).padding(.horizontal, 12)
    }

    /// "Don't send" beside "Send". A longer name wouldn't read well twice.
    private var no: String {
        let yes = session.question?.yes ?? ""
        return yes.isEmpty || yes.count > 8 || yes.contains(" ") ? "Don\u{2019}t" : "Don\u{2019}t \(yes.lowercased())"
    }

    private func row<Mark: View, Buttons: View>(
        title: String? = nil, @ViewBuilder mark: () -> Mark, @ViewBuilder buttons: () -> Buttons
    ) -> some View {
        HStack(spacing: 12) {
            mark()
            // An answer is shown whole. Words still being said only need to show their end.
            Text(title ?? session.text).font(.body16).monospacedDigit().lineLimit(title == nil ? nil : 2).truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8, content: buttons)
        }
        .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 12)
        .accessibilityElement(children: .contain)
    }

    private func badge(_ symbol: String, _ ink: Color, _ fill: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
            .frame(width: 36, height: 36).background(fill, in: Circle()).accessibilityHidden(true)
    }

    private func button(_ title: String, _ kind: PillButton.Kind, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(PillButton(kind: kind, palette: c))
    }
}

/// Five bars that move with the voice.
private struct LevelBars: View {
    let level: Float
    let color: Color
    private static let shape: [Double] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        // Hearing is closer to a logarithm of the level than to the level itself.
        let loud = min(1, max(0, (20 * log10(Double(max(level, 0.0001))) + 55) / 40))
        HStack(spacing: 3) {
            ForEach(LevelBars.shape.indices, id: \.self) { index in
                Capsule().fill(color).frame(width: 4, height: 5 + 23 * loud * LevelBars.shape[index])
            }
        }
        .animation(.linear(duration: 0.08), value: loud)
        .accessibilityHidden(true)
    }
}

enum Art {
    static func image(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:))
    }
}
