import AppKit
import SwiftUI

/// Draws the bar and the windows into picture files. Nothing appears on the screen, and no key is read into a picture.
@MainActor
enum Look {
    static func save(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        // The windows ask whether a key is saved. The real one stays out of this.
        Keychain.standIn = ""
        let send = Core.Event(name: "asking", text: "Send this to Priya Raman?", detail: "", seconds: nil, details: [("", "Thursday at 3 works for me. See you then.")],
                              yes: "Send", count: 0, answer: false)
        let long = "You have three meetings tomorrow. The first is at 9 with Priya, then lunch at 1 and a call with the bank at 4."
        let bars: [(String, (Session) -> Void)] = [
            ("rest", { $0.example(.idle) }),
            ("listening-quiet", { $0.example(.listening) }),
            ("listening-loud", { $0.example(.listening, level: 0.2) }),
            ("hearing", { $0.example(.listening, "Tell Priya Thursday at 3 works", level: 0.05) }),
            ("hearing-very-long", { $0.example(.listening, String(repeating: "Tell Priya that Thursday works for me. ", count: 8), level: 0.05) }),
            ("hearing-long", { $0.example(.listening, "Tell Priya that Thursday at 3 works for me and ask her to bring the plan", level: 0.05) }),
            ("typing", { $0.example(.typing) }),
            ("working", { $0.example(.working) }),
            ("working-hearing", { $0.example(.working, hearing: "Make it Friday") }),
            ("paused", { $0.example(.paused) }),
            ("stopped", { $0.example(.stopped) }),
            ("done", { $0.example(.done, "Sent") }),
            ("answer", { $0.example(.answer, "You\u{2019}re free after 4 today") }),
            ("answer-long", { $0.example(.answer, long) }),
            ("problem-key", { $0.example(.failed, "Your key isn\u{2019}t working", fix: .key) }),
            ("problem", { $0.example(.failed, "Something went wrong") }),
            ("fetching", { $0.example(.fetching, "Getting voice ready, 40%") }),
            ("ready", { $0.example(.ready, "Voice is ready") }),
            ("asking", { $0.example(.asking, question: send) }),
        ]
        for (name, set) in bars {
            let session = Session()
            set(session)
            picture(BarView(session: session).padding(12), "bar-\(name)", true, folder)
        }
        for dark in [true, false] {
            Keychain.standIn = "example"
            picture(SettingsView(), "settings", dark, folder)
            Keychain.standIn = ""
            for step in 1...3 { picture(SetupView(finish: {}, step: step), "setup-\(step)", dark, folder) }
        }
    }

    private static func picture(_ view: some View, _ name: String, _ dark: Bool, _ folder: URL) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark ? .darkGray : .lightGray
        window.contentView = host
        window.setContentSize(host.fittingSize)
        // Lets the view appear and settle before it is drawn.
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }
}
