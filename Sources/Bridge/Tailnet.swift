import Foundation

enum Tailnet {
    enum State: Equatable {
        case missing
        case stopped
        case taken
        case failed(String)
        case serving(String)
    }

    nonisolated static let https = 8443

    nonisolated static let cli = ["/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    @concurrent static func serve(_ port: UInt16, replacing stale: UInt16?) async -> State {
        guard cli != nil else { return .missing }
        guard let status = json(run(["status", "--json"]).output), status["BackendState"] as? String == "Running",
              let name = (status["Self"] as? [String: Any])?["DNSName"] as? String else { return .stopped }
        let address = "https://" + name.trimmingCharacters(in: CharacterSet(charactersIn: ".")) + ":\(https)"
        let proxy = proxy()
        if proxy == target(port) { return .serving(address) }
        if let proxy, proxy != stale.map(target) { return .taken }
        let result = run(["serve", "--bg", "--yes", "--https=\(https)", String(port)])
        guard result.status == 0 else { return .failed(result.output.split(separator: "\n").first.map(String.init) ?? "") }
        return .serving(address)
    }

    @concurrent static func owner() async -> String? {
        guard let status = json(run(["status", "--json"]).output), let id = (status["Self"] as? [String: Any])?["UserID"] as? NSNumber else { return nil }
        return ((status["User"] as? [String: Any])?[id.stringValue] as? [String: Any])?["LoginName"] as? String
    }

    @concurrent static func others() async -> [String]? {
        guard let status = json(run(["status", "--json"]).output), let me = (status["Self"] as? [String: Any])?["UserID"] as? NSNumber else { return nil }
        return (status["Peer"] as? [String: [String: Any]] ?? [:]).values.compactMap { peer in
            guard peer["OS"] as? String == "macOS", peer["Online"] as? Bool == true, peer["UserID"] as? NSNumber != me, let name = peer["DNSName"] as? String else { return nil }
            return "https://" + name.trimmingCharacters(in: CharacterSet(charactersIn: ".")) + ":\(https)"
        }
    }

    @concurrent static func stop(_ port: UInt16) async {
        guard cli != nil, proxy() == target(port) else { return }
        _ = run(["serve", "--https=\(https)", "off"])
    }

    nonisolated private static func target(_ port: UInt16) -> String { "http://127.0.0.1:\(port)" }

    nonisolated private static func proxy() -> String? {
        let web = json(run(["serve", "status", "--json"]).output)?["Web"] as? [String: Any]
        let site = web?.first { $0.key.hasSuffix(":\(https)") }?.value as? [String: Any]
        return ((site?["Handlers"] as? [String: Any])?["/"] as? [String: Any])?["Proxy"] as? String
    }

    nonisolated private static func json(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    nonisolated private static func run(_ arguments: [String]) -> (status: Int32, output: String) {
        guard let cli else { return (-1, "") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = arguments.contains("--json") ? FileHandle.nullDevice : pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}
