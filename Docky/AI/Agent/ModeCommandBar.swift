//
//  ModeCommandBar.swift
//  Docky
//
//  "Ask Claude…" from the mode switcher: type what you want ("make a
//  Reading mode that allows Kindle and holds everything except my mom",
//  "make the dock smaller in Building"), review Claude's plan, apply it.
//

import AppKit
import SwiftUI

final class ModeCommandBar {
    static let shared = ModeCommandBar()

    private var panel: DockFloatingPanel<ModeCommandBarView>?

    private init() {}

    func show() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = DockFloatingPanel(acceptsKey: true) {
            ModeCommandBarView(onClose: { [weak self] in self?.dismiss() })
        }
        panel.presentAboveDock()
        self.panel = panel
    }

    func dismiss() {
        panel?.dismissAnimated()
        panel = nil
    }
}

struct ModeCommandBarView: View {
    let onClose: () -> Void

    @State private var instruction = ""
    @State private var isWorking = false
    @State private var plan: AssistantPlan?
    @State private var errorMessage: String?
    @State private var auth: ClaudeAuthState = .unknown
    @FocusState private var fieldFocused: Bool

    private let suggestions = [
        "Make a Reading mode with Kindle and Preview that holds everything",
        "In Writing, let messages from my family through",
        "Start a 50 minute Building session",
        "Apply the minimalist template",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.purple)
                TextField("Ask Claude to change your modes or dock…", text: $instruction)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($fieldFocused)
                    .onSubmit(run)
                    .disabled(isWorking)
                if isWorking {
                    ProgressView().controlSize(.small)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let plan {
                planView(plan)
            } else if !isWorking, instruction.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button(suggestion) { instruction = suggestion }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !auth.isUsable, auth != .unknown, auth != .checking {
                Text(auth.summary)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(width: 520)
        .onAppear {
            fieldFocused = true
            Task { auth = await ClaudeCLI.shared.authStatus() }
        }
    }

    @ViewBuilder
    private func planView(_ plan: AssistantPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plan.reply)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(plan.modes ?? [], id: \.id) { mode in
                Label {
                    Text("\(ModeStore.shared.mode(id: mode.id) == nil ? "New" : "Update") mode: \(mode.name)")
                } icon: {
                    Image(systemName: mode.resolvedSymbol).foregroundStyle(Color(hex: mode.color) ?? .accentColor)
                }
            }
            ForEach(plan.deleteModeIDs ?? [], id: \.self) { id in
                Label("Delete mode: \(id)", systemImage: "trash").foregroundStyle(.red)
            }
            ForEach((plan.settings ?? [:]).keys.sorted(), id: \.self) { key in
                Label("Set \(key)", systemImage: "slider.horizontal.3")
            }
            if let template = plan.applyTemplate {
                Label("Apply template: \(template)", systemImage: "rectangle.3.group")
            }
            if let target = plan.switchToMode {
                Label("Switch to \(ModeStore.shared.mode(id: target)?.name ?? target)", systemImage: "arrow.right.circle")
            }
            if let minutes = plan.startFocusMinutes {
                Label("Start a \(Int(minutes))-minute focus session", systemImage: "timer")
            }
            HStack {
                Spacer()
                Button("Discard") { self.plan = nil }
                if !plan.isEmpty {
                    Button("Apply") { apply(plan) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    private func run() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        plan = nil
        Task {
            do {
                plan = try await ModeAuthor.shared.plan(for: text)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func apply(_ plan: AssistantPlan) {
        do {
            try ModeAuthor.shared.apply(plan)
            onClose()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
