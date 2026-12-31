import Carbon
import Foundation

struct GlobalHotKeyActions {
    var onToggleOverlay: @MainActor () -> Void
    var onToggleLock: @MainActor () -> Void
    var onAdvanceOffset: @MainActor () -> Void
    var onDelayOffset: @MainActor () -> Void
    var onResetOffset: @MainActor () -> Void
}

/// System-wide hotkeys using Carbon RegisterEventHotKey (no Accessibility permissions required).
@MainActor
final class GlobalHotKeyManager {
    private enum ActionID: UInt32, CaseIterable {
        case toggleOverlay = 1
        case toggleLock = 2
        case advanceOffset = 3
        case delayOffset = 4
        case resetOffset = 5

        var keyCode: UInt32 {
            switch self {
            case .toggleOverlay: UInt32(kVK_ANSI_L)
            case .toggleLock: UInt32(kVK_ANSI_K)
            case .advanceOffset: UInt32(kVK_RightArrow)
            case .delayOffset: UInt32(kVK_LeftArrow)
            case .resetOffset: UInt32(kVK_ANSI_0)
            }
        }
    }

    private static let signature: OSType = 0x4C495253 // 'LIRS'

    private final class RegistrationBox {
        var handlerRef: EventHandlerRef?
        var hotKeyRefs: [EventHotKeyRef] = []

        func unregisterAll() {
            for ref in hotKeyRefs {
                UnregisterEventHotKey(ref)
            }
            hotKeyRefs.removeAll()
            if let handlerRef {
                RemoveEventHandler(handlerRef)
                self.handlerRef = nil
            }
        }

        deinit { unregisterAll() }
    }

    private let box = RegistrationBox()
    private var actions: GlobalHotKeyActions?

    func register(actions: GlobalHotKeyActions) {
        unregisterAll()
        self.actions = actions

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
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
                guard status == noErr, hotKeyID.signature == GlobalHotKeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    manager.dispatch(id: id)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
        guard installStatus == noErr, let handlerRef else { return }
        box.handlerRef = handlerRef

        let modifiers = UInt32(controlKey | optionKey)
        for action in ActionID.allCases {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let status = RegisterEventHotKey(
                action.keyCode,
                modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                box.hotKeyRefs.append(ref)
            }
        }
    }

    func unregisterAll() {
        box.unregisterAll()
        actions = nil
    }

    private func dispatch(id: UInt32) {
        guard let action = ActionID(rawValue: id), let actions else { return }
        switch action {
        case .toggleOverlay: actions.onToggleOverlay()
        case .toggleLock: actions.onToggleLock()
        case .advanceOffset: actions.onAdvanceOffset()
        case .delayOffset: actions.onDelayOffset()
        case .resetOffset: actions.onResetOffset()
        }
    }
}
