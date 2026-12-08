//
//  DockyCTL.swift
//  Docky
//
//  `betterdock`: the Docky binary doubles as a command-line tool when it is
//  invoked through a `betterdock` symlink (Settings → Automation installs
//  one in ~/.local/bin) or with `ctl` as its first argument. Commands go to
//  the running dock over CommandTransport; mode files can be listed and
//  edited even when the dock isn't running. `betterdock mcp` serves the same
//  commands to an agent over MCP (stdio).
//

import AppKit
import Foundation

enum DockyCTL {
    /// The app this CLI talks to: the bundle it lives in (so a renamed demo
    /// copy talks to itself), or the installed BetterDock when run via the symlink.
    static let appBundleIdentifier = AppIdentity.bundleIdentifier

    /// Returns an exit code when this process was started as the CLI,
    /// nil to continue launching the app.
    static func runIfInvoked(arguments: [String]) -> Int32? {
        let invokedName = URL(fileURLWithPath: arguments.first ?? "").lastPathComponent
        var args = Array(arguments.dropFirst())
        if invokedName == "betterdock" || invokedName == "dockyctl" {
            // invoked via symlink (`dockyctl` is the name before the BetterDock rename)
        } else if args.first == "ctl" {
            args.removeFirst()
        } else {
            return nil
        }
        return run(args)
    }

    static func run(_ args: [String]) -> Int32 {
        guard let command = args.first else {
            print(helpText)
            return 0
        }
        let rest = Array(args.dropFirst())

        switch command {
        case "help", "-h", "--help":
            print(helpText)
            return 0
        case "mcp":
            MCPServer().run()
            return 0
        case "install":
            return install()
        case "migrate":
            // Same one-time import the app runs at launch, without starting the UI.
            print(IdentityMigrator.runIfNeeded() ?? "Nothing to migrate.")
            return 0
        case "selftest":
            return SelfTest.run(includeClaude: rest.contains("--claude"))
        case "raw":
            guard let json = rest.first else { return fail("usage: betterdock raw '<json>'") }
            return printResult(sendRaw(json, timeout: 120))
        default:
            break
        }

        guard let (cmd, cmdArgs) = parse(command, rest) else {
            return fail("Unknown command. Run `betterdock help`.")
        }
        let timeout: TimeInterval = cmd == "mode.author" || cmd == "notifications.digest" ? 180 : 10
        return printResult(send(cmd, args: cmdArgs, timeout: timeout), plain: ["status", "activity.get"].contains(cmd) ? false : nil)
    }

    // MARK: Parsing

    private static func parse(_ command: String, _ rest: [String]) -> (String, [String: AnyJSON])? {
        func arg(_ index: Int) -> String? { rest.indices.contains(index) ? rest[index] : nil }
        let flags = Set(rest.filter { $0.hasPrefix("--") })

        switch command {
        case "status": return ("status", [:])
        case "activity": return ("activity.get", [:])
        case "settings": return ("settings.list", [:])
        case "get":
            guard let name = arg(0) else { return nil }
            return ("setting.get", ["name": .string(name)])
        case "set":
            guard let name = arg(0), let value = arg(1) else { return nil }
            return ("setting.set", ["name": .string(name), "value": .string(value)])
        case "focus":
            switch arg(0) {
            case "start": return ("focus.start", arg(1).flatMap(Double.init).map { ["minutes": .number($0)] } ?? [:])
            case "stop": return ("focus.stop", [:])
            default: return nil
            }
        case "mode", "modes":
            switch arg(0) ?? "list" {
            case "list": return ("mode.list", [:])
            case "get": return arg(1).map { ("mode.get", ["id": .string($0)]) }
            case "switch": return arg(1).map { ("mode.switch", ["id": .string($0), "force": .bool(flags.contains("--force"))]) }
            case "stay": return ("mode.stay", [:])
            case "delete": return arg(1).map { ("mode.delete", ["id": .string($0)]) }
            case "undo": return arg(1).map { ("mode.undo", ["id": .string($0)]) }
            case "schema": return ("mode.schema", [:])
            case "path": return ("mode.path", [:])
            case "author":
                let words = rest.dropFirst().filter { !$0.hasPrefix("--") }
                guard !words.isEmpty else { return nil }
                return ("mode.author", ["instruction": .string(words.joined(separator: " ")), "dryRun": .bool(flags.contains("--dry-run"))])
            case "save":
                guard let source = arg(1) else { return nil }
                let data = source == "-" ? FileHandle.standardInput.readDataToEndOfFile() : (try? Data(contentsOf: URL(fileURLWithPath: source))) ?? Data()
                guard let json = try? JSONDecoder().decode(AnyJSON.self, from: data) else { return nil }
                return ("mode.save", ["mode": json])
            default: return nil
            }
        case "template", "templates":
            switch arg(0) ?? "list" {
            case "list": return ("template.list", [:])
            case "apply": return arg(1).map { ("template.apply", ["id": .string($0), "scope": .string(flags.contains("--appearance") ? "appearance" : "everything")]) }
            case "undo": return ("template.undo", [:])
            case "save": return arg(1).map { _ in ("template.save", ["name": .string(rest.dropFirst().joined(separator: " "))]) }
            default: return nil
            }
        case "notifications", "held":
            switch arg(0) ?? "list" {
            case "list": return ("notifications.list", [:])
            case "release": return arg(1).map { ("notifications.release", ["id": .string($0)]) }
            case "dismiss": return arg(1).map { ("notifications.dismiss", ["id": .string($0)]) }
            case "digest": return ("notifications.digest", [:])
            default: return nil
            }
        case "profile", "profiles":
            switch arg(0) ?? "list" {
            case "list": return ("profile.list", [:])
            case "switch": return arg(1).map { _ in ("profile.switch", ["id": .string(rest.dropFirst().joined(separator: " "))]) }
            default: return nil
            }
        case "claude":
            return ("claude.status", [:])
        case "icons":
            switch arg(0) ?? "reload" {
            case "reload":
                return ("icons.reload", arg(1).map { ["bundleID": .string($0)] } ?? [:])
            default:
                return nil
            }
        default:
            return nil
        }
    }

    // MARK: Transport

    static var isDockRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: appBundleIdentifier).isEmpty
    }

    static func send(_ cmd: String, args: [String: AnyJSON], timeout: TimeInterval) -> AnyJSON {
        if let offline = offlineResult(cmd, args: args) { return offline }
        let request = AnyJSON.object(["cmd": .string(cmd), "args": .object(args)])
        guard let data = try? JSONEncoder().encode(request) else {
            return error("Couldn't encode the command.")
        }
        return sendRaw(String(decoding: data, as: UTF8.self), timeout: timeout)
    }

    static func sendRaw(_ json: String, timeout: TimeInterval) -> AnyJSON {
        guard isDockRunning else {
            return error("BetterDock isn't running. Open it, then try again.")
        }
        let id = UUID().uuidString
        let replyURL = CommandTransport.replyURL(for: id)
        try? FileManager.default.createDirectory(at: CommandTransport.repliesDirectoryURL, withIntermediateDirectories: true)

        DistributedNotificationCenter.default().postNotificationName(
            CommandTransport.notificationName,
            object: nil,
            userInfo: [CommandTransport.jsonKey: json, CommandTransport.replyKey: id],
            deliverImmediately: true
        )

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let data = try? Data(contentsOf: replyURL),
               let reply = try? JSONDecoder().decode(AnyJSON.self, from: data) {
                try? FileManager.default.removeItem(at: replyURL)
                return reply
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return error("BetterDock didn't answer within \(Int(timeout))s.")
    }

    /// Mode files work without the dock running, so an agent can prepare
    /// modes before Docky starts.
    private static func offlineResult(_ cmd: String, args: [String: AnyJSON]) -> AnyJSON? {
        let dir = ModeStore.directoryURL
        switch cmd {
        case "mode.schema":
            return ok(AnyJSON(FocusModeSchema.json))
        case "mode.path":
            return ok(.string(dir.path))
        default:
            break
        }
        guard !isDockRunning else { return nil }

        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func load() -> [FocusMode] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            return urls.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("_") }
                .compactMap { try? decoder.decode(FocusMode.self, from: Data(contentsOf: $0)) }
                .sorted { ($0.order ?? Int.max, $0.name) < ($1.order ?? Int.max, $1.name) }
        }
        func toJSON<T: Encodable>(_ value: T) -> AnyJSON {
            (try? decoder.decode(AnyJSON.self, from: encoder.encode(value))) ?? .null
        }

        switch cmd {
        case "mode.list":
            return ok(toJSON(load()))
        case "mode.get":
            guard let id = args["id"]?.stringValue, let mode = load().first(where: { $0.id == id }) else {
                return error("Mode not found.")
            }
            return ok(toJSON(mode))
        case "mode.save":
            guard let raw = args["mode"], let data = try? encoder.encode(raw),
                  let mode = try? decoder.decode(FocusMode.self, from: data) else {
                return error("Invalid mode JSON. See `betterdock mode schema`.")
            }
            let normalized = mode.normalized()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            do {
                try encoder.encode(normalized).write(to: dir.appendingPathComponent("\(normalized.id).json"), options: .atomic)
                return ok(toJSON(normalized))
            } catch {
                return self.error(error.localizedDescription)
            }
        case "mode.delete":
            guard let id = args["id"]?.stringValue else { return error("Missing id.") }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(FocusMode.slug(from: id)).json"))
            return ok(.bool(true))
        default:
            return nil
        }
    }

    // MARK: Output

    private static func ok(_ result: AnyJSON) -> AnyJSON {
        .object(["ok": .bool(true), "result": result])
    }

    private static func error(_ message: String) -> AnyJSON {
        .object(["ok": .bool(false), "error": .string(message)])
    }

    @discardableResult
    private static func printResult(_ reply: AnyJSON, plain: Bool? = nil) -> Int32 {
        if reply["ok"]?.boolValue != true {
            return fail(reply["error"]?.stringValue ?? "Failed.")
        }
        let result = reply["result"] ?? .null
        if case let .string(text) = result {
            print(text)
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(result) { print(String(decoding: data, as: UTF8.self)) }
        }
        return 0
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("betterdock: \(message)\n".utf8))
        return 1
    }

    // MARK: Install

    /// Symlinks this binary as `~/.local/bin/betterdock`.
    @discardableResult
    static func install() -> Int32 {
        do {
            let path = try installSymlink()
            print("Installed \(path)")
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    static var symlinkURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/betterdock")
    }

    @discardableResult
    static func installSymlink() throws -> String {
        let target = Bundle.main.executableURL?.resolvingSymlinksInPath().path
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        let link = symlinkURL
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target)
        repointLegacySymlink(to: target)
        return link.path
    }

    /// Builds before the BetterDock rename installed `~/.local/bin/dockyctl`.
    /// If that link still points at a copy of this app, point it here so
    /// scripts and MCP configs that use it keep working.
    private static func repointLegacySymlink(to target: String) {
        let legacy = symlinkURL.deletingLastPathComponent().appendingPathComponent("dockyctl")
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: legacy.path),
              destination.hasSuffix("/Contents/MacOS/Docky") || destination.hasSuffix("/Contents/MacOS/BetterDock")
        else { return }
        try? FileManager.default.removeItem(at: legacy)
        try? FileManager.default.createSymbolicLink(atPath: legacy.path, withDestinationPath: target)
    }

    static let helpText = """
    betterdock: control BetterDock from a terminal, a script, or an agent.

      betterdock status                       current mode, focus, activity, held notifications
      betterdock mode list | get <id> | path | schema
      betterdock mode switch <id> [--force]   --force skips the mode's entry countdown
      betterdock mode stay                    cancel a pending switch
      betterdock mode save <file.json | ->    create or replace a mode
      betterdock mode delete <id> | undo <id>
      betterdock mode author "<instruction>" [--dry-run]
                                              Claude writes or edits a mode for you
      betterdock focus start [minutes] | stop
      betterdock settings                     list settings and their types
      betterdock get <name> | set <name> <value>
      betterdock template list | apply <id> [--appearance] | undo | save <name>
      betterdock notifications [list] | release <id> | dismiss <id> | digest
      betterdock activity                     latest activity classification
      betterdock profile list | switch <name>
      betterdock icons reload [bundleID]      clear and reload cached app icons
      betterdock claude                       Claude sign-in status
      betterdock raw '{"cmd":"…","args":{…}}'
      betterdock mcp                          MCP server on stdio (claude mcp add docky -- betterdock mcp)
      betterdock install                      symlink this tool to ~/.local/bin/betterdock
    """
}
