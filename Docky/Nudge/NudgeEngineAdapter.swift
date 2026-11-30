//
//  NudgeEngineAdapter.swift
//  Docky
//
//  Connects NudgeBridge to the NudgeCore engine.
//

import Foundation

final class NudgeEngineAdapter {
    private weak var bridge: NudgeBridge?

    init(bridge: NudgeBridge) {
        self.bridge = bridge
    }

    func start() {
        bridge?.update(connected: false, email: nil)
    }

    func signIn() {
        bridge?.update(status: "Google sign-in isn't set up yet.")
    }

    func signOut() {}

    func refresh() {}

    func complete(taskID: String, listID: String) {}
}
