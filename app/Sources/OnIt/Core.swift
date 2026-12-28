import AppKit
import Foundation

/// Runs one request in onit-core: events come back a line at a time, and the person's words go in the same way.
final class Core {
    struct Event {
        let name: String
        let text: String
        /// The same in technical words. It isn't shown.
        let detail: String
        let seconds: Double?
        let details: [(label: String, value: String)]
        let yes: String?
        /// How many of the things said during the task it has taken in.
        let count: Int
        /// It answers a question, rather than saying that a task is finished.
        let answer: Bool
    }

    private let process = Process()
    private let input = Pipe()
    private var held = Data()

    /// `onEvent` runs on the main queue. A nil event means the program has ended.
    init(request: String, provider: Provider, key: String?, before: [[String]], listening: Bool,
         onEvent: @escaping (Event?) -> Void) throws {
        let folder = Bundle.main.executableURL!.deletingLastPathComponent()
        process.executableURL = ProcessInfo.processInfo.environment["ONIT_CORE"].map { URL(fileURLWithPath: $0) }
            ?? folder.appendingPathComponent("onit-core")
        // "--" keeps a request that starts with a dash from being read as an option.
        process.arguments = ["--provider", provider.rawValue, "--driver", Core.driver, "--own-driver", Core.usesOwn ? "yes" : "no",
                             "--listening", listening ? "yes" : "no"]
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier { process.arguments! += ["--front", "\(front)"] }
        process.arguments! += ["--", request]
        var environment = ProcessInfo.processInfo.environment
        environment["ONIT_API_KEY"] = key
        // Not an argument, because every program on the Mac can list those.
        environment["ONIT_BEFORE"] = (try? JSONSerialization.data(withJSONObject: before)).map { String(decoding: $0, as: UTF8.self) }
        process.environment = environment
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                guard let self else { return }
                if data.isEmpty { return onEvent(nil) }
                self.held.append(data)
                while let end = self.held.firstIndex(of: 10) {
                    let line = Data(self.held[..<end])
                    self.held = Data(self.held[(end + 1)...])
                    if let event = Core.read(line) { onEvent(event) }
                }
            }
        }
        // Writing to a program that has just ended must not end this one.
        signal(SIGPIPE, SIG_IGN)
        try process.run()
    }

    func say(_ word: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data((word + "\n").utf8))
    }

    /// Stops at once. If the program doesn't leave by itself, it is ended.
    func stop() {
        say("stop")
        let process = process
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if process.isRunning { process.terminate() }
        }
    }

    private static func read(_ line: Data) -> Event? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let name = object["event"] as? String else { return nil }
        let details = (object["details"] as? [[String]] ?? []).filter { $0.count == 2 }.map { (label: $0[0], value: $0[1]) }
        return Event(name: name, text: object["text"] as? String ?? "", detail: object["detail"] as? String ?? "", seconds: object["seconds"] as? Double,
                     details: details, yes: object["yes"] as? String, count: object["count"] as? Int ?? 0, answer: object["answer"] as? Bool ?? false)
    }

    /// The newer driver inside OnIt.app. It is much faster, but works only with permissions given to OnIt itself.
    static let own = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("cua-driver").path
    static let hasOwn = FileManager.default.isExecutableFile(atPath: own)
    static var usesOwn: Bool { hasOwn && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() }

    /// Until OnIt has its permissions, a driver installed on this Mac does the work with its own.
    static var driver: String { usesOwn ? own : installed ?? own }

    /// An app doesn't get the person's PATH, so the usual places are tried.
    static var installed: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/cua-driver", "/usr/local/bin/cua-driver", "/opt/homebrew/bin/cua-driver",
                "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }
}
