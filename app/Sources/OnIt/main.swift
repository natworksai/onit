import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Floats over every app and space. It takes the keyboard only while the person types in it.
final class BarPanel: NSPanel {
    var mayType = false
    override var canBecomeKey: Bool { mayType }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = Session()
    private var panel: BarPanel!
    private var host: NSHostingView<BarView>!
    private var status: NSStatusItem!
    private var settings: NSWindow?
    private var setup: NSWindow?
    private var shortcut: HotKey?
    private var changes: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        host = NSHostingView(rootView: BarView(session: session))
        panel = BarPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "OnIt"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = host
        // OnIt is almost never the active app, so the pointer is followed whatever app is.
        host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        fit(first: true)
        panel.orderFrontRegardless()

        session.openSettings = { [weak self] in self?.showSettings() }
        session.openSetup = { [weak self] in self?.showSetup() }
        // A published value is announced before it is set, so the bar is measured a moment later.
        changes = session.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.update() }
        shortcut = HotKey(key: kVK_Space, modifiers: cmdKey | shiftKey) { [weak self] down in
            MainActor.assumeIsolated { self?.session.shortcut(down: down) }
        }
        menu()
        // Nobody is at the Mac when its screen is off or locked, so nothing is listened to then.
        let off: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.session.voiceOff() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: off)
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: off)
        // Without both permissions OnIt works slowly or not at all, and nothing else would tell the person why.
        if !UserDefaults.standard.bool(forKey: "setUp") || (Core.hasOwn && !Core.usesOwn) { showSetup() }
        // If macOS asks whether OnIt may use the saved key, it does so now and not in the middle of a request.
        Task.detached { _ = Keychain.key(for: Provider(rawValue: UserDefaults.standard.string(forKey: "provider") ?? "") ?? .openai) }
        // OnIt's own voice too, so the first reply can be spoken.
        if Kokoro.works, Speaker.isOn { Task.detached(priority: .utility) { try? await Kokoro.shared.load() } }
        // Voice is loaded before it is needed, so the first words aren't kept waiting.
        if Microphone.allowed, Speech.isDownloaded { Task.detached(priority: .utility) { try? await Speech.shared.load() } }
    }

    func applicationWillTerminate(_ notification: Notification) { session.stop() }

    @objc func mouseEntered(_ event: NSEvent) { session.hovering = true }
    @objc func mouseExited(_ event: NSEvent) { session.hovering = false }

    private func update() {
        let typing = session.phase == .typing
        if typing != panel.mayType {
            panel.mayType = typing
            if typing {
                panel.makeKeyAndOrderFront(nil)
            } else {
                // Taking the panel off the screen for an instant gives the keyboard back to the app under it.
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        fit(first: false)
    }

    /// Keeps the middle of the lower edge where it is, so the bar grows upwards from wherever it was dragged to.
    private func fit(first: Bool) {
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let area = (panel.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let foot = first ? NSPoint(x: area.midX, y: area.minY + 20) : NSPoint(x: panel.frame.midX, y: panel.frame.minY)
        let x = min(max(foot.x - size.width / 2, area.minX), max(area.minX, area.maxX - size.width))
        let y = min(foot.y, max(area.minY, area.maxY - size.height))
        let frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        if frame != panel.frame {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
        }
    }

    private func menu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let mark = Art.image("onit-menu-bar") {
            mark.size = NSSize(width: 18, height: 18)
            mark.isTemplate = true
            status.button?.image = mark
        } else {
            status.button?.title = "OnIt"
        }
        status.button?.setAccessibilityLabel("OnIt")
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Set up OnIt", action: #selector(showSetup), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit OnIt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu

        // Without an Edit menu, Command-V does nothing in the key field.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }

    @objc private func showSettings() {
        if settings == nil { settings = window("OnIt settings", SettingsView()) }
        show(settings)
    }

    @objc private func showSetup() {
        // Closing the window drops it, so opening it again starts at the first step.
        if setup?.isVisible != true {
            setup = window("Set up OnIt", SetupView { [weak self] in
                UserDefaults.standard.set(true, forKey: "setUp")
                self?.setup?.close()
                self?.setup = nil
            })
        }
        show(setup)
    }

    private func window(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(Palette.dark.surface) : NSColor(Palette.light.surface) }
        window.contentView = NSHostingView(rootView: view)
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
        return window
    }

    private func show(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--hear" {
    setvbuf(stdout, nil, _IOLBF, 0)
    Task { @MainActor in
        await Recording.test(CommandLine.arguments[2])
        exit(0)
    }
    dispatchMain()
}

// `OnIt --echo "reply|heard"` prints whether what was heard counts as the reply itself. It makes no sound.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--echo" {
    let parts = CommandLine.arguments[2].split(separator: "|").map { Speaker.plain(String($0)) }
    print(parts.count == 2 && Speaker.isEcho(parts[1], of: parts[0]) ? "echo" : "speech")
    exit(0)
}

// `OnIt --look FOLDER` saves a picture of every state of the bar and of each window, without showing anything.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--look" {
    MainActor.assumeIsolated { Look.save(to: URL(fileURLWithPath: CommandLine.arguments[2])) }
    exit(0)
}

// `OnIt --say VOICE FILE.wav "text"` writes speech to a file, without a sound, and prints how long it took.
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "--say" {
    Task {
        do {
            let voice = VoiceName(rawValue: CommandLine.arguments[2]) ?? .heart
            let start = Date()
            try await Kokoro.shared.load()
            let ready = Date()
            _ = try await Kokoro.shared.wav(CommandLine.arguments[4], voice: voice)
            let first = Date()
            let wav = try await Kokoro.shared.wav(CommandLine.arguments[4], voice: voice)
            print(String(format: "ready %.2f s, first %.0f ms, again %.0f ms", ready.timeIntervalSince(start),
                         first.timeIntervalSince(ready) * 1000, Date().timeIntervalSince(first) * 1000))
            try wav.write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
        } catch { print("failed: \(error)"); exit(1) }
        exit(0)
    }
    dispatchMain()
}

// One timed request without the bar, for tests: `OnIt --run low "the request"`. The key stays inside OnIt and onit-core.
// `OnIt --run stand-in "the request"` asks testbed/standin.py in place of a real model, without the key and free of charge.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--run" {
    let practice = CommandLine.arguments[2] == "stand-in"
    let process = Process()
    process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("onit-core")
    let model = practice ? ["--provider", "stand-in", "--base", "http://127.0.0.1:8124", "--model", "stand-in"]
        : ["--provider", "openai", "--effort", CommandLine.arguments[2]]
    process.arguments = model + ["--driver", Core.driver, "--own-driver", Core.usesOwn ? "yes" : "no", "--", CommandLine.arguments[3]]
    var environment = ProcessInfo.processInfo.environment
    environment["ONIT_API_KEY"] = practice ? "stand-in" : Keychain.key(for: .openai)
    process.environment = environment
    // onit-core stops when its input closes, so this one stays open until it ends.
    let input = Pipe()
    process.standardInput = input
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    // Nobody is there to answer a question. In practice, on test pages, it is yes. With a real model it is no.
    var rest = Data()
    while true {
        let piece = output.fileHandleForReading.availableData
        if piece.isEmpty { break }
        FileHandle.standardOutput.write(piece)
        rest.append(piece)
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            let event = try? JSONSerialization.jsonObject(with: Data(rest[rest.startIndex..<end])) as? [String: Any]
            rest = Data(rest[rest.index(after: end)...])
            if event?["event"] as? String == "asking" {
                try? input.fileHandleForWriting.write(contentsOf: Data((practice ? "yes\n" : "no\n").utf8))
            }
        }
    }
    process.waitUntilExit()
    exit(process.terminationStatus)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
