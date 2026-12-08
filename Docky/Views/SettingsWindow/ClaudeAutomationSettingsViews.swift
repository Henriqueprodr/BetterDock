//
//  ClaudeAutomationSettingsViews.swift
//  Docky
//
//  Claude (your subscription via Claude Code) and Automation (betterdock, MCP,
//  URL scheme, config files). Nudge's pane is in Nudge/UI/NudgeSettingsView.swift.
//

import AppKit
import SwiftUI

struct ClaudeSettingsView: View {
    @State private var auth: ClaudeAuthState = .unknown
    @State private var binaryPath = UserDefaults.standard.string(forKey: ClaudeCLI.binaryPathKey) ?? ""
    @State private var configDir = UserDefaults.standard.string(forKey: ClaudeCLI.configDirKey) ?? ""
    @State private var fastModel = UserDefaults.standard.string(forKey: ClaudeCLI.fastModelKey) ?? ClaudeCLI.defaultFastModel
    @State private var smartModel = UserDefaults.standard.string(forKey: ClaudeCLI.smartModelKey) ?? ClaudeCLI.defaultSmartModel
    @State private var testOutput: String?
    @State private var isTesting = false

    var body: some View {
        Form {
            Section("Account") {
                Text("BetterDock uses your own Claude Code login, so AI features run on your Claude subscription. BetterDock never sees your credentials: it runs the `claude` command you already signed into.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Status") {
                    Text(auth.summary)
                        .foregroundStyle(auth.isUsable ? .green : .secondary)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Check Again") { check() }
                    if case .signedOut = auth {
                        Button("Copy Login Command") { copy(configDir.isEmpty ? "claude auth login" : "CLAUDE_CONFIG_DIR=\(configDir) claude auth login") }
                    }
                    if case .notInstalled = auth {
                        Link("Install Claude Code", destination: URL(string: "https://docs.anthropic.com/en/docs/claude-code")!)
                    }
                }
            }
            Section("Claude Code") {
                TextField("claude binary (blank = find automatically)", text: $binaryPath)
                    .onSubmit(saveConfig)
                TextField("Config directory for another account (optional)", text: $configDir)
                    .onSubmit(saveConfig)
                TextField("Fast model (digests)", text: $fastModel).onSubmit(saveConfig)
                TextField("Smart model (writing modes)", text: $smartModel).onSubmit(saveConfig)
                HStack {
                    Button("Save") { saveConfig() }
                    Button(isTesting ? "Testing…" : "Send a Test Prompt") { test() }.disabled(isTesting)
                }
                if let testOutput {
                    Text(testOutput).font(.caption).textSelection(.enabled)
                }
            }
            Section("Used for") {
                Label("Writing and editing modes from plain language (Ask Claude… in the dock)", systemImage: "wand.and.stars")
                Label("Digests of notifications held while you focused", systemImage: "text.badge.checkmark")
                Text("Classifying activity and notifications in real time runs on-device instead, so it costs nothing and stays private.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: check)
    }

    private func check() {
        auth = .checking
        Task {
            await ClaudeCLI.shared.invalidateBinaryCache()
            auth = await ClaudeCLI.shared.authStatus()
        }
    }

    private func saveConfig() {
        let defaults = UserDefaults.standard
        defaults.set(binaryPath, forKey: ClaudeCLI.binaryPathKey)
        defaults.set(configDir, forKey: ClaudeCLI.configDirKey)
        defaults.set(fastModel, forKey: ClaudeCLI.fastModelKey)
        defaults.set(smartModel, forKey: ClaudeCLI.smartModelKey)
        check()
    }

    private func test() {
        isTesting = true
        testOutput = nil
        Task {
            do {
                let result = try await ClaudeCLI.shared.ask("Reply with exactly: BetterDock is connected.", timeout: 60)
                testOutput = result.result
            } catch {
                testOutput = error.localizedDescription
            }
            isTesting = false
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct AutomationSettingsView: View {
    @State private var installed = FileManager.default.fileExists(atPath: DockyCTL.symlinkURL.path)
    @State private var message: String?

    private var mcpCommand: String { "claude mcp add betterdock -- \(DockyCTL.symlinkURL.path) mcp" }

    var body: some View {
        Form {
            Section("Command line") {
                Text("`betterdock` controls everything from a terminal or script: modes, focus sessions, settings, templates, held notifications.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(installed ? "Reinstall betterdock" : "Install betterdock") {
                        do {
                            let path = try DockyCTL.installSymlink()
                            installed = true
                            message = "Installed \(path)"
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                    if installed { Text(DockyCTL.symlinkURL.path).font(.caption).foregroundStyle(.secondary) }
                }
                Text("betterdock mode switch building\nbetterdock set tileSize 52\nbetterdock template apply minimalist\nbetterdock mode author \"a Reading mode with Kindle that holds everything\"")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            Section("Your agent (MCP)") {
                Text("Give Claude Code (or any MCP client) tools to read your activity and create, edit and switch modes, change settings and triage notifications.")
                    .font(.callout).foregroundStyle(.secondary)
                Text(mcpCommand)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(mcpCommand, forType: .string)
                    }
                    Button("Add to Claude Code") { addToClaudeCode() }
                        .disabled(!installed)
                }
            }
            Section("Files") {
                Text("Modes and templates are plain JSON files; edits are picked up live. `state/status.json` always has the current mode, activity and held notifications.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Reveal Modes") { reveal(ModeStore.directoryURL) }
                    Button("Reveal Templates") { reveal(TemplateStore.directoryURL) }
                    Button("Reveal Status") { reveal(StatusPublisher.statusFileURL) }
                }
            }
            Section("URL scheme") {
                Text("betterdock://mode/writing\nbetterdock://focus/start?minutes=50\nbetterdock://template/minimalist\nbetterdock://command?json={\"cmd\":\"status\"}")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let message {
                Text(message).font(.caption)
            }
        }
        .formStyle(.grouped)
    }

    private func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url.hasDirectoryPath ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
        StatusPublisher.shared.writeNow()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func addToClaudeCode() {
        Task {
            guard let binary = await ClaudeCLI.shared.binaryPath() else {
                message = "Claude Code isn't installed."
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["mcp", "add", "--scope", "user", "betterdock", "--", DockyCTL.symlinkURL.path, "mcp"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                process.waitUntilExit()
                let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                message = process.terminationStatus == 0 ? "Added. Restart Claude Code sessions to load the docky tools." : output
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
