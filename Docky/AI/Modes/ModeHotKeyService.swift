//
//  ModeHotKeyService.swift
//  Docky
//
//  Global mode shortcuts: ⌃⌥1…⌃⌥9 switch to the nth mode (with its entry
//  friction), ⌃⌥0 leaves modes. Same Carbon hot-key mechanism as the
//  Launchpad shortcut, under its own signature.
//

import AppKit
import Carbon

final class ModeHotKeyService {
    static let shared = ModeHotKeyService()

    static let enabledKey = "docky.modes.hotKeysEnabled"

    private let signature = OSType(0x444B4D44) // 'DKMD'
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?

    /// kVK_ANSI_0 … kVK_ANSI_9
    private static let digitKeyCodes: [UInt32] = [
        UInt32(kVK_ANSI_0), UInt32(kVK_ANSI_1), UInt32(kVK_ANSI_2), UInt32(kVK_ANSI_3), UInt32(kVK_ANSI_4),
        UInt32(kVK_ANSI_5), UInt32(kVK_ANSI_6), UInt32(kVK_ANSI_7), UInt32(kVK_ANSI_8), UInt32(kVK_ANSI_9),
    ]

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            refresh()
        }
    }

    private init() {}

    func start() {
        installHandlerIfNeeded()
        refresh()
    }

    func refresh() {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs.removeAll()
        guard isEnabled, ModeStore.shared.isEnabled else { return }
        let modifiers = UInt32(controlKey | optionKey)
        for (digit, keyCode) in Self.digitKeyCodes.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature, id: UInt32(digit))
            if RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                hotKeyRefs.append(ref)
            }
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let service = Unmanaged<ModeHotKeyService>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == service.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let digit = Int(hotKeyID.id)
            Task { @MainActor in
                let store = ModeStore.shared
                if digit == 0 {
                    store.requestSwitch(to: nil, source: .user)
                } else if digit <= store.modes.count {
                    store.requestSwitch(to: store.modes[digit - 1].id, source: .user)
                }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }
}
