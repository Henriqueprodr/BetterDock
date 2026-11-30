//
//  ClaudeCLI.swift
//  Docky
//
//  Uses the user's own logged-in Claude Code CLI (`claude`) so AI features
//  run on their Claude subscription. Docky never handles Anthropic
//  credentials: it spawns `claude -p`, which authenticates with the
//  user's existing `claude auth login` (Keychain / ~/.claude).
//
//  This follows the claude-subscription-login recipe: configurable binary,
//  a cleaned child environment (so a Docky started from inside a Claude
//  Code session isn't attached to it), the prompt on stdin, stdout parsed
//  as JSON with stderr kept separate, and `--json-schema` for structured
//  output.
//

import Foundation

nonisolated enum ClaudeAuthState: Equatable {
    case unknown
    case checking
    case signedIn(method: String, provider: String?)
    case customEndpoint(String)
    case signedOut
    case notInstalled
    case failed(String)

    var summary: String {
        switch self {
        case .unknown: return String(localized: "Not checked yet")
        case .checking: return String(localized: "Checking…")
        case let .signedIn(method, provider):
            let via = method == "oauth_token" ? "Claude subscription" : method
            if let provider, provider != "firstParty" { return "Signed in (\(via), \(provider))" }
            return "Signed in (\(via))"
        case let .customEndpoint(url): return "Custom API endpoint (\(url))"
        case .signedOut: return String(localized: "Not signed in. Run `claude auth login` in a terminal, then check again.")
        case .notInstalled: return String(localized: "Claude Code isn't installed. Install it, or set its path below.")
        case let .failed(message): return message
        }
    }

    var isUsable: Bool {
        switch self {
        case .signedIn, .customEndpoint: return true
        default: return false
        }
    }
}

nonisolated struct ClaudeResult: Decodable {
    let result: String?
    let isError: Bool?
    let subtype: String?
    let structuredOutput: AnyJSON?
    let sessionID: String?

    enum CodingKeys: String, CodingKey {
        case result
        case isError = "is_error"
        case subtype
        case structuredOutput = "structured_output"
        case sessionID = "session_id"
    }
}

nonisolated enum ClaudeCLIError: LocalizedError {
    case notInstalled
    case timedOut
    case failed(String)
    case unparseable(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "Claude Code isn't installed (looked for `claude`)."
        case .timedOut: return "Claude didn't answer in time."
        case let .failed(message): return message
        case let .unparseable(output): return "Unexpected output from Claude: \(output.prefix(200))"
        }
    }
}

actor ClaudeCLI {
    static let shared = ClaudeCLI()

    static let binaryPathKey = "docky.ai.claudeBinaryPath"
    static let configDirKey = "docky.ai.claudeConfigDirectory"
    static let fastModelKey = "docky.ai.fastModel"
    static let smartModelKey = "docky.ai.smartModel"

    static let defaultFastModel = "claude-haiku-5-5"
    static let defaultSmartModel = "claude-sonnet-5-5"

    private static let environmentKeysToRemove: Set<String> = [
        "CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_HOST_SESSION_ID",
        "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_MESSAGING_SOCKET",
        "CLAUDE_CODE_MESSAGING_TOKEN", "CLAUDE_CODE_EXECPATH", "CLAUDE_EFFORT", "CLAUDE_PID",
        "CLAUDE_AGENT_SDK_VERSION", "ELECTRON_RUN_AS_NODE",
    ]

    private var resolvedBinary: String?

    // MARK: Configuration

    private var defaults: UserDefaults { .standard }

    var fastModel: String {
        defaults.string(forKey: Self.fastModelKey).flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultFastModel
    }

    var smartModel: String {
        defaults.string(forKey: Self.smartModelKey).flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultSmartModel
    }

    func invalidateBinaryCache() {
        resolvedBinary = nil
    }

    /// The configured path, else `claude` from the user's login shell PATH
    /// (GUI apps don't inherit it), else the usual install locations.
    func binaryPath() async -> String? {
        if let configured = defaults.string(forKey: Self.binaryPathKey), !configured.isEmpty {
            return FileManager.default.isExecutableFile(atPath: configured) ? configured : nil
        }
        if let resolvedBinary { return resolvedBinary }

        let home = NSHomeDirectory()
        let candidates = [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        if let fromShell = try? await run(
            executable: "/bin/zsh",
            arguments: ["-lc", "command -v claude"],
            stdin: nil,
            timeout: 10,
            environment: ProcessInfo.processInfo.environment
        ).stdout.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromShell.isEmpty, FileManager.default.isExecutableFile(atPath: fromShell) {
            resolvedBinary = fromShell
            return fromShell
        }
        resolvedBinary = candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        return resolvedBinary
    }

    private func childEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in Self.environmentKeysToRemove { environment.removeValue(forKey: key) }
        environment["CLAUDE_CODE_ENTRYPOINT"] = "docky"
        environment["ENABLE_CLAUDEAI_MCP_SERVERS"] = "false"
        environment["CLAUDE_CODE_AUTO_CONNECT_IDE"] = "0"
        if let dir = defaults.string(forKey: Self.configDirKey), !dir.isEmpty {
            environment["CLAUDE_CONFIG_DIR"] = dir
        }
        // GUI apps get a minimal PATH; claude's own node/helpers may need more.
        let extra = ["\(NSHomeDirectory())/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = (extra + [path]).joined(separator: ":")
        return environment
    }

    // MARK: Auth

    /// `claude auth status --json`; no API request is made.
    func authStatus() async -> ClaudeAuthState {
        guard let binary = await binaryPath() else { return .notInstalled }
        let environment = childEnvironment()
        if let baseURL = environment["ANTHROPIC_BASE_URL"], !baseURL.isEmpty {
            return .customEndpoint(baseURL)
        }
        do {
            let output = try await run(
                executable: binary,
                arguments: ["auth", "status", "--json"],
                stdin: nil,
                timeout: 20,
                environment: environment
            )
            guard let data = output.stdout.data(using: .utf8),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                return .failed("Couldn't read `claude auth status`.")
            }
            guard json["loggedIn"] as? Bool == true else { return .signedOut }
            return .signedIn(
                method: json["authMethod"] as? String ?? "unknown",
                provider: json["apiProvider"] as? String
            )
        } catch ClaudeCLIError.timedOut {
            return .failed("Timed out checking Claude sign-in. Try again.")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Requests

    /// One-shot request. With `schema`, Claude returns validated JSON in
    /// `structuredOutput`. No tools, MCP servers or slash commands are
    /// enabled, and the session isn't persisted.
    func ask(
        _ prompt: String,
        system: String? = nil,
        schema: [String: Any]? = nil,
        model: String? = nil,
        timeout: TimeInterval = 90
    ) async throws -> ClaudeResult {
        guard let binary = await binaryPath() else { throw ClaudeCLIError.notInstalled }

        var arguments = [
            "-p",
            "--output-format", "json",
            "--model", model ?? fastModel,
            "--tools", "",
            "--disable-slash-commands",
            "--permission-mode", "dontAsk",
            "--no-session-persistence",
        ]
        // Claude rejects --strict-mcp-config when an admin-managed MCP config exists.
        if !FileManager.default.fileExists(atPath: "/Library/Application Support/ClaudeCode/managed-mcp.json") {
            arguments.append("--strict-mcp-config")
        }
        if let system {
            arguments += ["--append-system-prompt", system]
        }
        if let schema {
            let data = try JSONSerialization.data(withJSONObject: schema)
            arguments += ["--json-schema", String(decoding: data, as: UTF8.self)]
        }

        let output = try await run(
            executable: binary,
            arguments: arguments,
            stdin: prompt,
            timeout: timeout,
            environment: childEnvironment(),
            workingDirectory: AppIdentity.supportDirectoryURL
        )

        guard let data = output.stdout.data(using: .utf8), !data.isEmpty else {
            throw ClaudeCLIError.failed(output.stderr.isEmpty ? "Claude returned nothing." : output.stderr)
        }
        let result: ClaudeResult
        do {
            result = try JSONDecoder().decode(ClaudeResult.self, from: data)
        } catch {
            throw ClaudeCLIError.unparseable(output.stdout)
        }
        if result.isError == true {
            throw ClaudeCLIError.failed(result.result ?? result.subtype ?? "Claude reported an error.")
        }
        return result
    }

    /// Structured request decoded straight into `T`.
    func askStructured<T: Decodable>(
        _ type: T.Type,
        prompt: String,
        system: String? = nil,
        schema: [String: Any],
        model: String? = nil,
        timeout: TimeInterval = 90
    ) async throws -> T {
        let result = try await ask(prompt, system: system, schema: schema, model: model, timeout: timeout)
        guard let structured = result.structuredOutput else {
            throw ClaudeCLIError.unparseable(result.result ?? "")
        }
        let data = try JSONEncoder().encode(structured)
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Process

    nonisolated struct ProcessOutput: Sendable {
        let stdout: String
        let stderr: String
        let status: Int32
    }

    private func run(
        executable: String,
        arguments: [String],
        stdin: String?,
        timeout: TimeInterval,
        environment: [String: String],
        workingDirectory: URL? = nil
    ) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            if let workingDirectory {
                try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
                process.currentDirectoryURL = workingDirectory
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            let stdinPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = stdinPipe

            // Read both pipes concurrently so a chatty stderr can't fill
            // its buffer and stall the child.
            let collector = OutputCollector()
            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                collector.appendStdout(handle.availableData)
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                collector.appendStderr(handle.availableData)
            }

            let finished = ResumeOnce(continuation)
            process.terminationHandler = { process in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                collector.appendStdout(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                collector.appendStderr(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                let (out, err) = collector.strings()
                finished.resume(with: .success(ProcessOutput(stdout: out, stderr: err, status: process.terminationStatus)))
            }

            do {
                try process.run()
            } catch {
                finished.resume(with: .failure(
                    (error as NSError).code == NSFileNoSuchFileError ? ClaudeCLIError.notInstalled : error
                ))
                return
            }

            if let stdin, let data = stdin.data(using: .utf8) {
                stdinPipe.fileHandleForWriting.write(data)
            }
            try? stdinPipe.fileHandleForWriting.close()

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning {
                    process.terminate()
                    finished.resume(with: .failure(ClaudeCLIError.timedOut))
                }
            }
        }
    }
}

private nonisolated final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()

    func appendStdout(_ data: Data) {
        lock.lock(); stdout.append(data); lock.unlock()
    }

    func appendStderr(_ data: Data) {
        lock.lock(); stderr.append(data); lock.unlock()
    }

    func strings() -> (String, String) {
        lock.lock(); defer { lock.unlock() }
        return (String(decoding: stdout, as: UTF8.self), String(decoding: stderr, as: UTF8.self))
    }
}

private nonisolated final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
