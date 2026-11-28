// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AppKit
import Carbon.HIToolbox
import SnipshotCore

/// System wide hotkeys, registered from the configured list.
@MainActor
final class Hotkeys {
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    /// The entry behind each registered number.
    private var numbers: [UInt32: UUID] = [:]
    private var registered: Set<UUID> = []
    var onPress: ((UUID) -> Void)?

    func isRegistered(_ id: UUID) -> Bool { registered.contains(id) }

    /// Replaces the registered hotkeys. While `disabled`, only the hotkey that enables them again is kept.
    func register(_ entries: [HotkeyEntry], disabled: Bool) {
        unregister()
        installHandler()
        var number: UInt32 = 1
        for entry in entries where entry.keys.isUsable && entry.task.job != .none {
            if disabled && entry.task.job != .disableHotkeys { continue }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x53685831), id: number)
            // The same combination used twice registers only once.
            if RegisterEventHotKey(UInt32(entry.keys.keyCode), UInt32(entry.keys.modifiers), id, GetApplicationEventTarget(),
                                   OptionBits(kEventHotKeyExclusive), &reference) == noErr, let reference {
                references.append(reference)
                numbers[number] = entry.id
                registered.insert(entry.id)
                number += 1
            }
        }
    }

    func unregister() {
        references.forEach { UnregisterEventHotKey($0) }
        references.removeAll()
        numbers.removeAll()
        registered.removeAll()
    }

    private func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            let number = id.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let entry = hotkeys.numbers[number] { hotkeys.onPress?(entry) }
                }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
